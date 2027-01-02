/*
 *  BRWorld.h
 *  The game without its pictures: plain C, a fixed time step, no clock and no random numbers of its own.
 *  Lengths are field units: the field is always BR_WIDTH wide, y grows downwards.
 */
#ifndef BR_WORLD_H
#define BR_WORLD_H

#include <stdbool.h>
#include <stdint.h>

#define BR_WIDTH 320.0f
#define BR_HEIGHT 440.0f
#define BR_MAX_BRICKS 128
#define BR_STEP (1.0 / 240.0)

typedef struct { float x, y, w, h; } BRBox;

typedef struct {
  BRBox box;
  char kind;     /* the level file's letter */
  int8_t hits;   /* left before it breaks; 0 = gone, -1 = never breaks */
} BRBrick;

enum {
  BR_EVENT_WALL = 1 << 0,
  BR_EVENT_PADDLE = 1 << 1,
  BR_EVENT_BRICK = 1 << 2,
  BR_EVENT_LOST = 1 << 3,     /* the ball fell; it is on the paddle again */
  BR_EVENT_CLEARED = 1 << 4,
};

typedef struct {
  BRBrick bricks[BR_MAX_BRICKS];
  int brick_count, bricks_left;
  float ball_x, ball_y, ball_r;
  float vx, vy, speed;
  BRBox paddle;
  float paddle_target;       /* where the finger is: the paddle's middle moves there */
  bool launched;
  int points;                /* of the last step */
  BRBox changed;             /* union of the bricks the last step hit; w = 0 when none */
  double leftover;
} BRWorld;

void BRWorldReset(BRWorld *w, float speed);
/* rows: 8 characters each */
void BRWorldAddRow(BRWorld *w, int row, const char *text);
void BRWorldPutBallOnPaddle(BRWorld *w);
void BRWorldLaunch(BRWorld *w);
void BRWorldAimPaddle(BRWorld *w, float x);
/* Moves the world on by `seconds` in whole steps; returns the events, or-ed. Stops early at LOST and CLEARED. */
unsigned BRWorldAdvance(BRWorld *w, double seconds);

#endif
