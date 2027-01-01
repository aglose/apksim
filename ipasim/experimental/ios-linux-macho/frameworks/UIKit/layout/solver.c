#include "solver.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// Every row reads: basic = c + sum(k * nonbasic). Free symbols (positions) may take any value; the others (sizes,
// slacks, errors) are >= 0, and so is the constant of each row whose basic symbol is one of them. Rows with such a
// basic symbol never contain free symbols, because a new row is solved for a free symbol whenever it has one.
enum { FREE, NONNEG, MARKER };
#define EPS 1e-9
#define FEAS 1e-3  // points: a contradiction smaller than this is rounding

typedef struct {
  int basic;  // symbol, -1 = objective, -2 = unused
  int n, cap;
  double c;
  LTerm *t;  // sorted by var
} Row;
typedef struct { int n, cap; int *rows; } Column;  // rows that may contain a symbol: a superset
typedef struct { double priority; int row; } Level;

struct LSolver {
  int explain;
  int nsym, symcap;
  unsigned char *kind;
  int *row_of;  // row where the symbol is basic, -1 = nonbasic
  int *tag_of;
  Column *cols;
  Row *rows;
  int nrows, rowcap;
  int *spare, nspare, sparecap;
  Level *levels;
  int nlevels, levelcap;
  LTerm *tmp;
  int tmpcap;
  int *conflict, nconflict, conflictcap;
};

#define GROW(ptr, cap, need)                                  \
  do {                                                        \
    if ((need) > (cap)) {                                     \
      (cap) = (need) > (cap) * 2 ? (need) + 8 : (cap) * 2;    \
      (ptr) = realloc((ptr), (size_t)(cap) * sizeof *(ptr));  \
    }                                                         \
  } while (0)

LSolver *ls_new(int explain) {
  LSolver *s = calloc(1, sizeof *s);
  s->explain = explain;
  return s;
}

void ls_free(LSolver *s) {
  if (!s) return;
  for (int i = 0; i < s->nsym; i++) free(s->cols[i].rows);
  for (int i = 0; i < s->nrows; i++) free(s->rows[i].t);
  free(s->kind), free(s->row_of), free(s->tag_of), free(s->cols), free(s->rows), free(s->spare), free(s->levels),
      free(s->tmp);
  free(s->conflict), free(s);
}

static int symbol(LSolver *s, int kind, int tag) {
  if (s->nsym == s->symcap) {
    int cap = s->symcap ? s->symcap * 2 : 64;
    s->kind = realloc(s->kind, (size_t)cap);
    s->row_of = realloc(s->row_of, (size_t)cap * sizeof(int));
    s->tag_of = realloc(s->tag_of, (size_t)cap * sizeof(int));
    s->cols = realloc(s->cols, (size_t)cap * sizeof(Column));
    s->symcap = cap;
  }
  int id = s->nsym++;
  s->kind[id] = (unsigned char)kind;
  s->row_of[id] = -1;
  s->tag_of[id] = tag;
  memset(&s->cols[id], 0, sizeof(Column));
  return id;
}

int ls_var(LSolver *s, int nonneg) { return symbol(s, nonneg ? NONNEG : FREE, -1); }

static int row_new(LSolver *s) {
  if (s->nspare) return s->spare[--s->nspare];
  GROW(s->rows, s->rowcap, s->nrows + 1);
  memset(&s->rows[s->nrows], 0, sizeof(Row));
  return s->nrows++;
}

static void row_drop(LSolver *s, int r) {
  s->rows[r].basic = -2;
  s->rows[r].n = 0;
  GROW(s->spare, s->sparecap, s->nspare + 1);
  s->spare[s->nspare++] = r;
}

static int row_find(const Row *r, int var) {
  int lo = 0, hi = r->n - 1;
  while (lo <= hi) {
    int mid = (lo + hi) >> 1, v = r->t[mid].var;
    if (v == var) return mid;
    if (v < var) lo = mid + 1; else hi = mid - 1;
  }
  return -1;
}

static void note(LSolver *s, int var, int row) {
  Column *c = &s->cols[var];
  if (c->n && c->rows[c->n - 1] == row) return;
  GROW(c->rows, c->cap, c->n + 1);
  c->rows[c->n++] = row;
}

// rows[r] += k * (terms + c), leaving out the term of symbol skip.
static void row_add(LSolver *s, int r, double k, const LTerm *t, int n, double c, int skip) {
  Row *row = &s->rows[r];
  GROW(s->tmp, s->tmpcap, row->n + n);
  LTerm *out = s->tmp;
  int i = 0, j = 0, m = 0;
  while (i < row->n || j < n) {
    if (j >= n || (i < row->n && row->t[i].var < t[j].var)) {
      if (row->t[i].var != skip) out[m++] = row->t[i];
      i++;
    } else if (i >= row->n || t[j].var < row->t[i].var) {
      if (t[j].var != skip) {
        out[m].var = t[j].var;
        out[m++].k = k * t[j].k;
        note(s, t[j].var, r);
      }
      j++;
    } else {
      double sum = row->t[i].k + k * t[j].k;
      if (row->t[i].var != skip && fabs(sum) > EPS) out[m].var = row->t[i].var, out[m++].k = sum;
      i++, j++;
    }
  }
  GROW(row->t, row->cap, m);
  memcpy(row->t, out, (size_t)m * sizeof(LTerm));
  row->n = m;
  row->c += k * c;
}

static void row_drop_term(Row *r, int at) {
  memmove(&r->t[at], &r->t[at + 1], (size_t)(r->n - at - 1) * sizeof(LTerm));
  r->n--;
}

// Makes the nonbasic symbol var basic in row r, whose basic symbol (if any) becomes nonbasic, and replaces var by that
// row everywhere else.
static void pivot(LSolver *s, int r, int var) {
  Row *row = &s->rows[r];
  int at = row_find(row, var), old = row->basic;
  double k = row->t[at].k;
  row_drop_term(row, at);
  double f = -1 / k;
  for (int i = 0; i < row->n; i++) row->t[i].k *= f;
  row->c *= f;
  if (old >= 0) {
    LTerm t = {old, 1 / k};
    s->row_of[old] = -1;
    row_add(s, r, 1, &t, 1, 0, -1);
    row = &s->rows[r];
  }
  row->basic = var;
  s->row_of[var] = r;
  Column *col = &s->cols[var];
  for (int i = 0; i < col->n; i++) {
    int other = col->rows[i];
    if (other == r) continue;
    Row *o = &s->rows[other];
    if (o->basic == -2) continue;
    int p = row_find(o, var);
    if (p < 0) continue;
    row_add(s, other, o->t[p].k, row->t, row->n, row->c, var);
    o = &s->rows[other];
    if (o->c < 0 && o->c > -1e-7 && o->basic >= 0 && s->kind[o->basic] != FREE) o->c = 0;
  }
  col->n = 0;
}

// The row that limits how far the nonbasic symbol var can grow, -1 = none.
static int leaving(LSolver *s, int var) {
  const Column *col = &s->cols[var];
  int best = -1;
  double limit = INFINITY;
  for (int i = 0; i < col->n; i++) {
    int r = col->rows[i];
    const Row *row = &s->rows[r];
    if (row->basic < 0 || s->kind[row->basic] == FREE) continue;
    int at = row_find(row, var);
    if (at < 0 || row->t[at].k >= -EPS) continue;
    double ratio = -row->c / row->t[at].k;
    if (ratio < limit - EPS || (ratio <= limit + EPS && best >= 0 && row->basic < s->rows[best].basic)) {
      if (ratio < limit) limit = ratio;
      best = r;
    }
  }
  return best;
}

static int level(LSolver *s, double priority) {
  int i = 0;
  while (i < s->nlevels && s->levels[i].priority > priority) i++;
  if (i < s->nlevels && s->levels[i].priority == priority) return s->levels[i].row;
  int r = row_new(s);
  s->rows[r].basic = -1;
  s->rows[r].c = 0;
  GROW(s->levels, s->levelcap, s->nlevels + 1);
  memmove(&s->levels[i + 1], &s->levels[i], (size_t)(s->nlevels - i) * sizeof(Level));
  s->nlevels++;
  s->levels[i].priority = priority;
  s->levels[i].row = r;
  return r;
}

static void add_cost(LSolver *s, double priority, int sym) {
  int obj = level(s, priority);
  if (s->row_of[sym] >= 0) {
    Row *b = &s->rows[s->row_of[sym]];
    row_add(s, obj, 1, b->t, b->n, b->c, -1);
  } else {
    LTerm t = {sym, 1};
    row_add(s, obj, 1, &t, 1, 0, -1);
  }
}

static void keep_conflict(LSolver *s, const Row *row, int tag) {
  s->nconflict = 0;
  GROW(s->conflict, s->conflictcap, row->n + 1);
  for (int i = 0; i < row->n; i++) {
    int t = s->tag_of[row->t[i].var], seen = t < 0;
    for (int j = 0; j < s->nconflict; j++) seen |= s->conflict[j] == t;
    if (!seen) s->conflict[s->nconflict++] = t;
  }
  int seen = 0;
  for (int j = 0; j < s->nconflict; j++) seen |= s->conflict[j] == tag;
  if (!seen) s->conflict[s->nconflict++] = tag;
}

// Row r reads 0 = c + terms, without free symbols. Finds a basis where it holds: 1, or 0 with the row dropped.
static int satisfy(LSolver *s, int r, int tag) {
  Row *row = &s->rows[r];
  if (row->c < 0) {
    for (int i = 0; i < row->n; i++) row->t[i].k = -row->t[i].k;
    row->c = -row->c;
  }
  // Mostly one symbol that no other row uses can take the slack.
  for (int i = 0; i < row->n; i++) {
    int v = row->t[i].var;
    if (row->t[i].k > -EPS || s->kind[v] != NONNEG) continue;
    int alone = 1;
    for (int j = 0; alone && j < s->cols[v].n; j++) {
      int o = s->cols[v].rows[j];
      if (o != r && s->rows[o].basic >= 0 && s->kind[s->rows[o].basic] != FREE && row_find(&s->rows[o], v) >= 0)
        alone = 0;
    }
    if (alone) return pivot(s, r, v), 1;
  }
  int art = symbol(s, NONNEG, -1);
  row->basic = art;
  s->row_of[art] = r;
  for (int guard = 0; guard < 10000; guard++) {
    row = &s->rows[r];
    int enter = -1;
    double least = -EPS;
    for (int i = 0; i < row->n; i++) {
      if (s->kind[row->t[i].var] == MARKER || row->t[i].k >= least) continue;
      enter = row->t[i].var;
      if (guard > 200) break;  // Bland's rule: the first one, which cannot cycle
      least = row->t[i].k;
    }
    if (enter < 0 || row->c <= 0) break;
    int out = leaving(s, enter);
    if (out < 0) break;
    pivot(s, out, enter);
    if (out == r) {
      int at = row_find(&s->rows[r], art);
      if (at >= 0) row_drop_term(&s->rows[r], at);
      for (int i = 0; i < s->cols[art].n; i++) {
        Row *o = &s->rows[s->cols[art].rows[i]];
        int p = row_find(o, art);
        if (o->basic != -2 && p >= 0) row_drop_term(o, p);
      }
      return 1;
    }
  }
  row = &s->rows[r];
  if (row->c > FEAS) {
    if (s->explain) keep_conflict(s, row, tag);
    s->row_of[art] = -1;
    row_drop(s, r);
    return 0;
  }
  // Holds already: any symbol can carry the row, at the value 0.
  int best = -1;
  for (int i = 0; i < row->n; i++) {
    if (s->kind[row->t[i].var] == MARKER) continue;
    if (best < 0 || fabs(row->t[i].k) > fabs(row->t[best].k)) best = i;
  }
  s->row_of[art] = -1;
  row->c = 0;
  row->basic = -1;
  if (best < 0) row_drop(s, r);
  else pivot(s, r, row->t[best].var);
  return 1;
}

int ls_add(LSolver *s, const LTerm *terms, int n, double c, int rel, double priority, int tag) {
  int required = priority >= L_REQUIRED;
  int r = row_new(s);
  Row *row = &s->rows[r];
  row->basic = -1, row->n = 0, row->c = c;
  for (int i = 0; i < n; i++) {
    int b = s->row_of[terms[i].var];
    if (b >= 0) row_add(s, r, terms[i].k, s->rows[b].t, s->rows[b].n, s->rows[b].c, -1);
    else {
      LTerm t = {terms[i].var, 1};
      row_add(s, r, terms[i].k, &t, 1, 0, -1);
    }
  }
  row = &s->rows[r];
  int free_at = -1;
  for (int i = 0; i < row->n; i++)
    if (s->kind[row->t[i].var] == FREE && (free_at < 0 || fabs(row->t[i].k) > fabs(row->t[free_at].k))) free_at = i;
  int free_var = free_at < 0 ? -1 : row->t[free_at].var;

  // Slack and error symbols: row + extra = 0.
  LTerm extra[2];
  int nextra = 0, plus = -1, minus = -1, slack = -1;
  if (rel != L_EQ) {
    slack = symbol(s, NONNEG, tag);
    extra[nextra].var = slack, extra[nextra++].k = rel == L_GE ? -1 : 1;
  }
  if (!required) {
    if (rel != L_GE) plus = symbol(s, NONNEG, -1), extra[nextra].var = plus, extra[nextra++].k = -1;
    if (rel != L_LE) minus = symbol(s, NONNEG, -1), extra[nextra].var = minus, extra[nextra++].k = 1;
  } else if (rel == L_EQ && s->explain) {
    extra[nextra].var = symbol(s, MARKER, tag), extra[nextra++].k = 1;
  }

  if (free_var >= 0) {
    if (nextra) row_add(s, r, 1, extra, nextra, 0, -1);
    s->rows[r].basic = -1;
    pivot(s, r, free_var);
  } else if (required) {
    if (rel == L_EQ && row->n == 0) {
      int ok = fabs(row->c) <= FEAS;
      if (!ok && s->explain) keep_conflict(s, row, tag);
      row_drop(s, r);
      return ok;
    }
    if (nextra) row_add(s, r, 1, extra, nextra, 0, -1);
    return satisfy(s, r, tag);
  } else {
    // Feasible with the slack or the right one of the errors as the basic symbol.
    int above = row->c > 0, basic;
    if (rel == L_EQ) basic = above || row->c == 0 ? plus : minus;
    else if (rel == L_GE) basic = row->c >= 0 ? slack : minus;
    else basic = row->c <= 0 ? slack : plus;
    row_add(s, r, 1, extra, nextra, 0, -1);
    s->rows[r].basic = -1;
    pivot(s, r, basic);
    if (s->rows[r].c < 0) s->rows[r].c = 0;
  }
  if (plus >= 0) add_cost(s, priority, plus);
  if (minus >= 0) add_cost(s, priority, minus);
  return 1;
}

void ls_solve(LSolver *s) {
  int guard = 0;
  for (int l = 0; l < s->nlevels; l++) {
    for (;;) {
      Row *obj = &s->rows[s->levels[l].row];
      int enter = -1;
      double least = -1e-7;
      for (int i = 0; i < obj->n; i++) {
        int v = obj->t[i].var;
        if (obj->t[i].k >= least || s->kind[v] == MARKER) continue;
        int dearer = 0;  // would worsen a higher priority
        for (int h = 0; h < l && !dearer; h++) {
          Row *up = &s->rows[s->levels[h].row];
          int at = row_find(up, v);
          dearer = at >= 0 && up->t[at].k > 1e-7;
        }
        if (dearer) continue;
        enter = v;
        if (guard > 2000) break;  // Bland's rule
        least = obj->t[i].k;
      }
      if (enter < 0 || ++guard > 20000) break;
      int out = leaving(s, enter);
      if (out < 0) break;
      pivot(s, out, enter);
    }
  }
}

double ls_value(LSolver *s, int var) {
  int r = s->row_of[var];
  return r < 0 ? 0 : s->rows[r].c;
}

int ls_undetermined(LSolver *s, int var) { return s->kind[var] == FREE && s->row_of[var] < 0; }

int ls_conflict(LSolver *s, const int **tags) {
  *tags = s->conflict;
  return s->nconflict;
}
