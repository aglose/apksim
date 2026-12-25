#!/bin/bash
# Exercise the Cocoa producer without a window or a user's input.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
source scripts/jdk.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/probe.m" <<'PROBE'
#import "simwindow.m"
#include <assert.h>

static int pending(void) { return (qTail + QUEUE_SIZE - qHead) % QUEUE_SIZE; }

static void expectEvent(int type, int x) {
  assert(pending() > 0);
  Event e = queue[qHead];
  assert(e.type == type && e.x == x && e.y == -x);
  qHead = (qHead + 1) % QUEUE_SIZE;
}

int main(void) {
  for (int pair = 0; pair <= 1; pair++) {
    int down = pair ? EV_TOUCH2_DOWN : EV_DOWN;
    int move = pair ? EV_TOUCH2_MOVE : EV_MOVE;
    int up = pair ? EV_TOUCH2_UP : EV_UP;
    // Wrap the tail, then post more than a ringful of moves while the consumer is busy.
    qHead = qTail = QUEUE_SIZE - 2;
    long before = qSeq;
    post(down, 1, -1, 0);
    for (int i = 1; i <= 5000; i++) post(move, i, -i, 0);
    post(up, 2, -2, 0);
    fprintf(stderr, "pair=%d pending=%d last=%d\n", pair, pending(), queue[(qTail+QUEUE_SIZE-1)%QUEUE_SIZE].type);
    if (pending() != QUEUE_SIZE - 1 || qSeq - before != 5002) return 1;
    expectEvent(down, 1);
    for (int i = 1; i <= QUEUE_SIZE - 4; i++) expectEvent(move, i);
    assert(queue[qHead].nanos > 0);
    expectEvent(move, 5000);
    expectEvent(up, 2);
    // An empty queue must not overwrite a move already consumed.
    post(move, 3, -3, 0);
    expectEvent(move, 3);
    post(move, 4, -4, 0);
    post(EV_KEY, 5, -5, 0);
    post(move, 6, -6, 0);
    expectEvent(move, 4);
    expectEvent(EV_KEY, 5);
    expectEvent(move, 6);
    assert(!pending());
  }
  // Wheel ticks from a trackpad can outrun the consumer. A subsequent drag must start
  // without replaying every tick, and neither a reversal nor a different target can merge.
  for (int pair = 0; pair <= 1; pair++) {
    qHead = qTail = QUEUE_SIZE - 1;
    for (int i = 0; i < 5000; i++) post(EV_WHEEL, 10, -10, -0.125f);
    if (pair) post(EV_TOUCH2_CENTRE, 3, -3, 0);
    post(pair ? EV_TOUCH2_DOWN : EV_DOWN, 1, -1, 0);
    post(EV_KEY, 4, -4, 0);
    post(EV_WHEEL, 2, -2, 1);
    post(pair ? EV_TOUCH2_UP : EV_UP, 2, -2, 0);
    for (int i = 0; i < QUEUE_SIZE - 4; i++) expectEvent(EV_WHEEL, 10);
    if (pair) expectEvent(EV_TOUCH2_CENTRE, 3);
    expectEvent(pair ? EV_TOUCH2_DOWN : EV_DOWN, 1);
    if (!pair) expectEvent(EV_KEY, 4);
    expectEvent(pair ? EV_TOUCH2_UP : EV_UP, 2);
    assert(!pending());
  }
  qHead = qTail = QUEUE_SIZE - 1;
  long before = qSeq;
  for (int i = 0; i < 5000; i++) post(EV_WHEEL, 10, -10, -0.125f);
  if (pending() != QUEUE_SIZE - 4 || qSeq - before != 5000) return 2;
  float total = 0;
  while (pending()) {
    total += queue[qHead].v;
    expectEvent(EV_WHEEL, 10);
  }
  assert(total == -625.0f);
  post(EV_WHEEL, 10, -10, 0.25f);
  post(EV_WHEEL, 10, -10, 0.5f);
  post(EV_WHEEL, 11, -11, 1);
  post(EV_DOWN, 11, -11, 0);
  post(EV_MOVE, 12, -12, 0);
  post(EV_UP, 13, -13, 0);
  post(EV_WHEEL, 11, -11, 1);
  post(EV_WHEEL, 11, -12, 2);
  assert(queue[qHead].v == 0.25f);
  expectEvent(EV_WHEEL, 10);
  assert(queue[qHead].v == 0.5f);
  expectEvent(EV_WHEEL, 10);
  expectEvent(EV_WHEEL, 11);
  expectEvent(EV_DOWN, 11);
  expectEvent(EV_MOVE, 12);
  expectEvent(EV_UP, 13);
  expectEvent(EV_WHEEL, 11);
  assert(pending() == 1 && queue[qHead].y == -12 && queue[qHead].v == 2);
  // At the coalescing threshold a reversal, a different target or a key still has its own slot.
  for (int kind = 0; kind < 3; kind++) {
    qHead = qTail = 0;
    for (int i = 0; i < QUEUE_SIZE - 4; i++) post(EV_WHEEL, 1, -1, 1);
    int last = qTail;
    post(kind == 2 ? EV_KEY : EV_WHEEL, kind == 1 ? 2 : 1, -1, kind == 0 ? -1 : 1);
    assert(qTail == last + 1 && queue[last - 1].v == 1);
  }
  // A consumer may already have taken both downs. Each still needs its own lift.
  qHead = qTail = 0;
  post(EV_DOWN, 1, -1, 0);
  post(EV_TOUCH2_DOWN, 2, -2, 0);
  expectEvent(EV_DOWN, 1);
  expectEvent(EV_TOUCH2_DOWN, 2);
  for (int i = 0; i < 5000; i++) post(EV_KEY, 4, -4, 0);
  post(EV_TOUCH2_UP, 2, -2, 0);
  post(EV_UP, 1, -1, 0);
  for (int i = 0; i < QUEUE_SIZE - 3; i++) expectEvent(EV_KEY, 4);
  expectEvent(EV_TOUCH2_UP, 2);
  expectEvent(EV_UP, 1);
  assert(!pending());
  puts("PASS: window moves, wheel backlog, wraparound, release and ordering");
}
PROBE
clang -O2 -fobjc-arc -Inative -I"$JDK/include" -I"$JDK/include/darwin" \
  -framework Cocoa -framework Accelerate -framework QuartzCore -framework Metal -framework SceneKit \
  -framework IOSurface -framework AVFoundation -framework CoreMedia -framework CoreVideo \
  -framework UniformTypeIdentifiers -framework AuthenticationServices \
  "$tmp/probe.m" native/canvas.m native/agentsession.m -o "$tmp/probe"
"$tmp/probe"
