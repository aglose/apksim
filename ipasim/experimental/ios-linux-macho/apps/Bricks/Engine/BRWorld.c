#include "BRWorld.h"

#include <math.h>
#include <string.h>

#define COLUMNS 8
#define MARGIN 4.0f
#define GAP 3.0f
#define TOP 40.0f
#define BRICK_H 16.0f
#define PADDLE_SPEED 900.0f

static float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }

static BRBox join(BRBox a, BRBox b) {
  if (a.w <= 0) return b;
  float x = fminf(a.x, b.x), y = fminf(a.y, b.y);
  BRBox r = {x, y, fmaxf(a.x + a.w, b.x + b.w) - x, fmaxf(a.y + a.h, b.y + b.h) - y};
  return r;
}

void BRWorldReset(BRWorld *w, float speed) {
  memset(w, 0, sizeof *w);
  w->speed = speed;
  w->ball_r = 5;
  w->paddle = (BRBox){BR_WIDTH / 2 - 32, BR_HEIGHT - 30, 64, 10};
  w->paddle_target = BR_WIDTH / 2;
  BRWorldPutBallOnPaddle(w);
}

void BRWorldAddRow(BRWorld *w, int row, const char *text) {
  const float bw = (BR_WIDTH - 2 * MARGIN - (COLUMNS - 1) * GAP) / COLUMNS;
  for (int c = 0; c < COLUMNS && text[c]; c++) {
    if (text[c] == '.' || w->brick_count == BR_MAX_BRICKS) continue;
    BRBrick *b = &w->bricks[w->brick_count++];
    b->box = (BRBox){MARGIN + c * (bw + GAP), TOP + row * (BRICK_H + GAP), bw, BRICK_H};
    b->kind = text[c];
    b->hits = text[c] == 'X' ? -1 : text[c] == 'S' ? 2 : 1;
    if (b->hits > 0) w->bricks_left++;
  }
}

void BRWorldPutBallOnPaddle(BRWorld *w) {
  w->launched = false;
  w->vx = w->vy = 0;
  w->ball_x = w->paddle.x + w->paddle.w / 2;
  w->ball_y = w->paddle.y - w->ball_r;
  w->leftover = 0;
}

void BRWorldLaunch(BRWorld *w) {
  if (w->launched) return;
  w->launched = true;
  w->vx = w->speed * 0.6f;
  w->vy = -w->speed * 0.8f;
}

void BRWorldAimPaddle(BRWorld *w, float x) {
  w->paddle_target = clampf(x, w->paddle.w / 2, BR_WIDTH - w->paddle.w / 2);
}

/* Which side of the box the ball came through: 0 none, 1 left or right, 2 above or below. */
static int touches(const BRWorld *w, BRBox b) {
  float nx = clampf(w->ball_x, b.x, b.x + b.w), ny = clampf(w->ball_y, b.y, b.y + b.h);
  float dx = w->ball_x - nx, dy = w->ball_y - ny;
  if (dx * dx + dy * dy >= w->ball_r * w->ball_r) return 0;
  float into_x = w->ball_r + b.w / 2 - fabsf(w->ball_x - (b.x + b.w / 2));
  float into_y = w->ball_r + b.h / 2 - fabsf(w->ball_y - (b.y + b.h / 2));
  return into_x < into_y ? 1 : 2;
}

static unsigned step(BRWorld *w) {
  unsigned events = 0;
  float reach = PADDLE_SPEED * (float)BR_STEP, middle = w->paddle.x + w->paddle.w / 2;
  middle += clampf(w->paddle_target - middle, -reach, reach);
  w->paddle.x = middle - w->paddle.w / 2;
  if (!w->launched) {
    w->ball_x = middle;
    return 0;
  }

  w->ball_x += w->vx * (float)BR_STEP;
  w->ball_y += w->vy * (float)BR_STEP;
  if (w->ball_x < w->ball_r) { w->ball_x = w->ball_r; w->vx = fabsf(w->vx); events |= BR_EVENT_WALL; }
  if (w->ball_x > BR_WIDTH - w->ball_r) { w->ball_x = BR_WIDTH - w->ball_r; w->vx = -fabsf(w->vx); events |= BR_EVENT_WALL; }
  if (w->ball_y < w->ball_r) { w->ball_y = w->ball_r; w->vy = fabsf(w->vy); events |= BR_EVENT_WALL; }
  if (w->ball_y > BR_HEIGHT + w->ball_r) {
    BRWorldPutBallOnPaddle(w);
    return events | BR_EVENT_LOST;
  }

  if (w->vy > 0 && touches(w, w->paddle)) {
    /* The angle depends on where the paddle is hit, at most 60 degrees from straight up. */
    float off = clampf((w->ball_x - middle) / (w->paddle.w / 2), -1, 1), angle = off * (float)M_PI / 3;
    if (fabsf(angle) < 0.08f) angle = w->vx < 0 ? -0.08f : 0.08f;
    w->vx = w->speed * sinf(angle);
    w->vy = -w->speed * cosf(angle);
    w->ball_y = w->paddle.y - w->ball_r;
    events |= BR_EVENT_PADDLE;
  }

  for (int i = 0; i < w->brick_count; i++) {
    BRBrick *b = &w->bricks[i];
    int side = b->hits ? touches(w, b->box) : 0;
    if (!side) continue;
    if (side == 1) w->vx = copysignf(w->vx, w->ball_x - (b->box.x + b->box.w / 2));
    else w->vy = copysignf(w->vy, w->ball_y - (b->box.y + b->box.h / 2));
    if (b->hits > 0) {
      b->hits--;
      w->points += b->hits ? 5 : 10;
      w->changed = join(w->changed, b->box);
      if (b->hits == 0) w->bricks_left--;
    }
    events |= BR_EVENT_BRICK;
    break; /* one brick a step */
  }
  if (w->bricks_left == 0) events |= BR_EVENT_CLEARED;
  return events;
}

unsigned BRWorldAdvance(BRWorld *w, double seconds) {
  unsigned events = 0;
  w->points = 0;
  w->changed = (BRBox){0, 0, 0, 0};
  w->leftover += seconds;
  while (w->leftover >= BR_STEP) {
    w->leftover -= BR_STEP;
    events |= step(w);
    if (events & (BR_EVENT_LOST | BR_EVENT_CLEARED)) {
      w->leftover = 0;
      break;
    }
  }
  return events;
}
