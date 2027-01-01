// A linear constraint solver for Auto Layout: a sparse simplex tableau in the manner of Cassowary (Badros, Borning,
// Stuckey 2001). Required constraints hold exactly; optional ones are satisfied priority by priority, minimising the
// sum of absolute errors at each priority before looking at the next lower one.
#ifndef APX_LAYOUT_SOLVER_H
#define APX_LAYOUT_SOLVER_H
typedef struct LSolver LSolver;
typedef struct { int var; double k; } LTerm;
enum { L_LE = -1, L_EQ = 0, L_GE = 1 };
#define L_REQUIRED 1000.0

LSolver *ls_new(int explain);  // explain: keep track of which constraints a conflict involves (slower)
void ls_free(LSolver *);
int ls_var(LSolver *, int nonneg);  // a new variable; its value is 0 as long as nothing constrains it
// sum(terms) + c REL 0. tag names the constraint in conflicts. Returns 0 when it contradicts the required ones before
// it: it is then left out.
int ls_add(LSolver *, const LTerm *terms, int n, double c, int rel, double priority, int tag);
void ls_solve(LSolver *);  // minimises the errors; more constraints may be added afterwards, then solve again
double ls_value(LSolver *, int var);
int ls_undetermined(LSolver *, int var);  // a free variable nothing constrains
// After ls_add returned 0 with explain: the tags of the constraints involved.
int ls_conflict(LSolver *, const int **tags);
#endif
