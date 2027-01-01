"""Bricks: the physics has a fixed time step, so what a ball hits is known however fast the frames come."""
import re
import time

G, Y, B = (0x2A, 0x9D, 0x8F), (0xE9, 0xC4, 0x6A), (0x45, 0x7B, 0x9D)


def near(a, b, tolerance=6):
    return all(abs(x - y) <= tolerance for x, y in zip(a, b))


def rect(app, label):
    n = app.wait_for(label, lambda: next((n for n in app.nodes() if label in (n.text, n.desc)), None))
    return n.rect


def middle(r):
    return (r[0] + r[2]) / 2


def launch(app, x, y):
    """Holds the finger until the paddle has come, then lets the ball go."""
    app.cmd(f"touch down {x} {y}")
    time.sleep(0.8)
    app.cmd(f"touch up {x} {y}")


def tap_now(app, text):
    """A tap while things move: nothing to settle."""
    app.wait_text(text)
    app.cmd(f"tap-text {text}")


def check(app):
    app.wait_text("BRICKS")
    app.wait_text("No games yet")
    app.shot("menu")

    # First level, first ball. Six bricks, in the colours of Levels.plist.
    app.tap_text("Play")
    for text in ("Score 0", "Level 1", "Lives 3", "First Steps", "Tap to launch"):
        app.wait_text(text)
    w, h, ch, rows = app.pixels()
    l, t, r, b = rect(app, "6 bricks")
    places = [(int(l + (i + 0.5) * (r - l) / 6), (t + b) // 2) for i in range(6)]
    for (x, y), color in zip(places, (G, G, Y, Y, B, B)):
        c = tuple(rows[y][x * ch:x * ch + 3])
        app.expect(near(c, color), f"the brick at {x},{y} is {c}, not {color}")
    app.shot("level-1")

    # The paddle follows the finger and stops at the walls; the ball rides on it.
    y = h * 3 // 4
    app.cmd(f"touch down {w // 2} {y}")
    app.cmd(f"touch move {w * 3 // 4} {y}")
    app.wait_for("the paddle at the finger", lambda: abs(middle(rect(app, "Paddle")) - w * 3 / 4) <= 3)
    app.expect(abs(middle(rect(app, "Ball")) - w * 3 / 4) <= 3, f"the ball at {rect(app, 'Ball')}")
    app.cmd(f"touch move {w - 4} {y}")
    app.wait_for("the paddle at the right wall", lambda: abs(rect(app, "Paddle")[2] - w) <= 2)
    app.cmd(f"touch move {w // 2} {y}")
    app.wait_for("the paddle in the middle", lambda: abs(middle(rect(app, "Paddle")) - w / 2) <= 1)

    # From there one brick breaks and the ball falls beside the paddle.
    app.cmd(f"touch up {w // 2} {y}")
    app.no_text("Tap to launch")
    app.wait_text("Score 10", 20)
    app.shot("flying")
    app.wait_text("Lives 2", 20)
    app.wait_text("Score 10")
    app.settle()
    rect(app, "5 bricks")
    w, h, ch, rows = app.pixels()
    left = [near(rows[y][x * ch:x * ch + 3], c) for (x, y), c in zip(places, (G, G, Y, Y, B, B))]
    app.expect(sum(left) == 5, f"bricks drawn after one was hit: {left}")

    # The second ball, from the right: one more.
    launch(app, w * 7 // 8, h * 3 // 4)
    app.wait_text("Lives 1", 20)
    app.wait_text("Score 20")
    rect(app, "4 bricks")

    # Leaving the app pauses the game: nothing moves until Resume.
    launch(app, w // 2, h * 3 // 4)
    app.no_text("Tap to launch")
    app.cmd("home")
    time.sleep(0.5)
    app.cmd("resume")
    app.wait_text("Paused")
    app.settle()
    ball = rect(app, "Ball")
    app.shot("paused")
    time.sleep(0.5)
    app.expect(rect(app, "Ball") == ball, "the ball moves while the game is paused")
    app.cmd("tap-text Resume")
    app.no_text("Paused")
    app.wait_for("the ball moving again", lambda: rect(app, "Ball") != ball)
    tap_now(app, "Pause")
    app.wait_text("Give Up")
    app.settle()
    score = int(app.wait_text(re.compile(r"^Score \d+$")).text.split()[1])
    app.expect(score >= 20, f"score {score}")
    app.tap_text("Give Up")
    app.wait_text(re.compile(rf"^1\. {score} points, level 1, "))

    # A new game: from the left corner the ball clears the level, and the next one waits.
    app.tap_text("Play")
    app.wait_text("Score 0")
    app.wait_text("Lives 3")
    launch(app, 10, h * 3 // 4)
    app.wait_text("Level 2", 20)
    app.wait_text("Score 60")
    app.wait_text("Lives 3")
    app.wait_text("Warm-up")
    app.settle()
    rect(app, "18 bricks")
    app.shot("level-2")

    # Three balls lost end the game. The ball in flight leaves no trail: as many white pixels as it is large.
    launch(app, w * 7 // 8, h * 3 // 4)
    app.wait_text("Score 70", 20)
    w, h, ch, rows = app.pixels()
    wall = rect(app, "17 bricks")
    white = sum(1 for y in range(wall[3] + 10, h * 3 // 4) for x in range(w) if min(rows[y][x * ch:x * ch + 3]) > 250)
    app.expect(white <= 700, f"{white} white pixels where only a ball of about 470 can be")
    app.wait_text("Lives 2", 20)
    for lives in ("Lives 1", "Lives 0"):
        launch(app, w // 2, h * 3 // 4)
        app.wait_text(lives, 40)
    app.wait_text("Game Over")
    app.settle()
    app.shot("over")
    final = int(app.wait_text(re.compile(r"^Score \d+$")).text.split()[1])
    app.tap(w // 2, h // 2)
    app.wait_text(re.compile(rf"^1\. {final} points, level 2, "))
    app.wait_text(re.compile(rf"^2\. {score} points, level 1, "))

    # The demo plays by itself, gets to the second level, and does not count.
    app.cmd("tap-text Demo")
    app.wait_text("Demo")
    app.wait_text("Level 2", 90)
    tap_now(app, "End Demo")
    app.wait_text("BRICKS")
    app.settle()

    # Scores and the sound switch are kept.
    app.wait_text("Sound: On")
    app.tap_text("Sound: On")
    app.wait_text("Sound: Off")
    app.relaunch()
    app.wait_text("Sound: Off")
    app.wait_text(re.compile(rf"^1\. {final} points, level 2, "))
    app.expect(not app.find(re.compile(r"^3\. ")), "the demo's score was kept")
