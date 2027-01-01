"""Tiles2048: a mirror of the game's rules in Python plays along, so every tile on screen is known."""
import re

M64 = (1 << 64) - 1
UP, RIGHT, DOWN, LEFT = range(4)
TILE = {2: 0xEEE4DA, 4: 0xEDE0C8, 8: 0xF2B179, 16: 0xF59563, 32: 0xF67C5F, 64: 0xF65E3B, 128: 0xEDCF72, 256: 0xEDCC61}


class Mirror:
    def __init__(self, seed, cells=None, score=0):
        self.random, self.score, self.moves, self.history = seed, score, 0, []
        self.cells = list(cells) if cells else [0] * 16
        if not cells:
            self.spawn()
            self.spawn()

    def next(self):
        self.random = (self.random + 0x9E3779B97F4A7C15) & M64
        z = self.random
        z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & M64
        z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & M64
        return z ^ (z >> 31)

    def spawn(self):
        free = [i for i, v in enumerate(self.cells) if not v]
        i = free[self.next() % len(free)]
        self.cells[i] = 4 if self.next() % 10 == 0 else 2

    def slid(self, d):
        out, points = [0] * 16, 0
        for line in range(4):
            at = [{UP: s * 4 + line, DOWN: (3 - s) * 4 + line, LEFT: line * 4 + s, RIGHT: line * 4 + 3 - s}[d] for s in range(4)]
            values, done, merged = [self.cells[i] for i in at if self.cells[i]], [], False
            for v in values:
                if done and done[-1] == v and not merged:
                    done[-1], merged = v * 2, True
                    points += v * 2
                else:
                    done.append(v)
                    merged = False
            for i, v in zip(at, done):
                out[i] = v
        return out, points

    def move(self, d):
        out, points = self.slid(d)
        if out == self.cells:
            return False
        self.history.append((list(self.cells), self.score, self.random))
        self.cells, self.score, self.moves = out, self.score + points, self.moves + 1
        self.spawn()
        return True

    def undo(self):
        self.cells, self.score, self.random = self.history.pop()
        self.moves -= 1


def by_id(app, name):
    return app.wait_for(f"the node with id {name}", lambda: next((n for n in app.nodes() if n.id == name), None))


def label(app, name):
    n = by_id(app, name)
    return n.text or n.desc


def on_screen(app):
    cells = [0] * 16
    for n in app.nodes():
        m = re.fullmatch(r"cell-(\d)-(\d)", n.id)
        if m:
            cells[int(m[1]) * 4 + int(m[2])] = int(n.desc or n.text)
    return cells


def number(text):
    return int(re.sub(r"\D", "", text))


def same(app, game, when):
    app.wait_for(f"the board {game.cells} {when}, not {on_screen(app)}", lambda: on_screen(app) == game.cells, 5)
    app.expect(number(label(app, "score")) == game.score, f"score {label(app, 'score')} {when}, not {game.score}")
    moves = "1 move" if game.moves == 1 else f"{game.moves} moves"
    app.expect(label(app, "status").endswith(", " + moves), f"status {label(app, 'status')!r} {when}, not {moves}")


def swipe(app, d, settle=True, ms=120):
    l, t, r, b = board(app)
    x, y, k = (l + r) // 2, (t + b) // 2, (r - l) // 3
    dx, dy = {UP: (0, -k), RIGHT: (k, 0), DOWN: (0, k), LEFT: (-k, 0)}[d]
    app.cmd(f"swipe {x - dx} {y - dy} {x + dx} {y + dy} {ms}")
    if settle:
        app.settle()


def board(app):
    """The board's rectangle, from its corner tiles' cells: the plain view itself need not be an accessibility node."""
    w, h = map(int, re.match(r"(\d+)x(\d+)", app.cmd("display")).groups())
    return (32, h // 2 - w // 4, w - 32, h // 2 + w // 2) if h > w else (w // 2, 60, w - 60, h - 60)


def near(a, b, tolerance=4):
    return all(abs(x - y) <= tolerance for x, y in zip(a, b))


def rgb(hex):
    return hex >> 16 & 255, hex >> 8 & 255, hex & 255


def play_seed(app, seed):
    app.tap_text("New Game")
    app.tap_text("Play a Seed…")
    app.wait_text("Games with the same number get the same tiles.")
    app.type(str(seed))
    app.shot("seed")
    app.tap_text("Start")
    app.wait_text(f"Seed {seed}, 0 moves")
    return Mirror(seed)


def check(app):
    game = Mirror(1)
    same(app, game, "at the first launch")
    app.expect(label(app, "best") == "0", "best at first launch: " + label(app, "best"))
    app.shot("first")

    # A game by its number. Typed digits only: the field refuses the rest and the button waits for something to play.
    game = play_seed(app, 42)
    same(app, game, "in a new game of seed 42")
    for d in (LEFT, DOWN, LEFT, DOWN, RIGHT, DOWN, LEFT, UP, LEFT, DOWN):
        game.move(d)
        swipe(app, d)
        same(app, game, f"after {'up right down left'.split()[d]}")
    app.shot("played")

    # The tiles' colours, above their numbers.
    for n in app.nodes():
        if n.id.startswith("cell-") and int(n.desc or n.text) in TILE:
            l, t, r, b = n.rect
            c = app.pixel((l + r) // 2, t + 10)
            app.expect(near(c, rgb(TILE[int(n.desc or n.text)])), f"tile {n} has the colour {c}")
    w, h, ch, rows = app.pixels()
    app.expect(near(rows[h - 60][20 * ch:20 * ch + 3], rgb(0xFAF8EF)), f"background {tuple(rows[h - 60][20 * ch:20 * ch + 3])}")

    # Three swipes faster than their animations: every move counts and none is drawn halfway.
    for d in (RIGHT, UP, LEFT):
        game.move(d)
        swipe(app, d, settle=False, ms=60)
    app.settle()
    same(app, game, "after three quick swipes")

    # Undo goes back move by move; the best score stays.
    best = number(label(app, "best"))
    app.expect(best >= game.score > 0, f"best {best} after {game.score} points")
    for _ in range(3):
        game.undo()
        app.tap_text("Undo")
        same(app, game, "after undo")
    app.expect(number(label(app, "best")) == best, "undo changed the best score")

    # The running game is there after a relaunch, and goes on with the same tiles.
    app.relaunch()
    same(app, game, "after a relaunch")
    app.expect(number(label(app, "best")) == best, f"best {label(app, 'best')} after a relaunch, not {best}")
    for d in (DOWN, LEFT, UP):
        game.move(d)
        swipe(app, d)
        best = max(best, game.score)
    same(app, game, "after moves in the relaunched game")

    # Landscape: header beside the board, all of it on screen.
    app.cmd("rotate left")
    app.settle()
    w, h = map(int, re.match(r"(\d+)x(\d+)", app.cmd("display")).groups())
    app.expect(w > h, f"display {w}x{h} in landscape")
    same(app, game, "in landscape")
    tiles = [n for n in app.nodes() if n.id.startswith("cell-")]
    app.expect(all(0 <= n.rect[0] < n.rect[2] <= w and 0 <= n.rect[1] < n.rect[3] <= h for n in tiles), "tiles off screen in landscape")
    app.expect(all(abs((n.rect[2] - n.rect[0]) - (n.rect[3] - n.rect[1])) <= 2 for n in tiles), "tiles are not square in landscape")
    app.expect(by_id(app, "score").rect[2] < min(n.rect[0] for n in tiles), "the scores are not beside the board")
    status = by_id(app, "status").rect
    app.expect(status[3] - status[1] >= 28 and status[3] <= h, f"the line below the board is cut: {status}")
    app.shot("landscape")
    d = next(d for d in range(4) if game.move(d))
    swipe(app, d)
    best = max(best, game.score)
    same(app, game, "after a move in landscape")
    app.cmd("rotate portrait")
    app.settle()
    same(app, game, "back in portrait")

    # Win: 1024 + 1024. Numbers are grouped the way the locale does it.
    app.tap_text("New Game")
    app.tap_text("Challenge: Nearly There")
    app.wait_text("Nearly There, 0 moves")
    app.expect(label(app, "score") == "18,000", "score " + label(app, "score"))
    game = Mirror(7, [1024, 1024, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4], 18000)
    game.move(LEFT)
    swipe(app, LEFT)
    app.wait_text("You made 2048!")
    app.expect(label(app, "score") == "20,048", "score " + label(app, "score"))
    app.expect(number(label(app, "best")) == best, "a challenge counted for the best score")
    app.shot("won")
    swipe(app, DOWN)
    same(app, game, "after a swipe on a won game, before Keep Going")
    app.tap_text("Keep Going")
    app.no_text("You made 2048!")
    game.move(DOWN)
    swipe(app, DOWN)
    same(app, game, "after Keep Going")

    # Lose with the last move there is, and take it back.
    app.tap_text("New Game")
    app.tap_text("Challenge: Last Gasp")
    app.wait_text("Last Gasp, 0 moves")
    game = Mirror(11, [2, 4, 8, 16, 4, 8, 16, 32, 8, 16, 32, 64, 32, 64, 128, 128], 1500)
    swipe(app, UP)
    same(app, game, "after a swipe that moves nothing")
    game.move(RIGHT)
    swipe(app, RIGHT)
    app.wait_text("Game over")
    same(app, game, "when the game is lost")
    x1, y1, x2, y2 = by_id(app, "cell-3-3").rect
    app.expect(not near(app.pixel(x1 + 16, y1 + 16), rgb(TILE[256])), "the last tile is not under the veil")
    app.shot("over")
    app.tap_text("Undo")
    app.no_text("Game over")
    game.undo()
    same(app, game, "after undoing the lost move")

    # Dark mode changes the colours that are defined for it, at once.
    app.cmd("appearance dark")
    app.settle()
    c = app.pixel(20, app.pixels()[1] - 60)
    app.expect(near(c, rgb(0x1E1C1A)), f"dark background {c}")
    app.shot("dark")
    app.cmd("appearance light")
    app.settle()

    # German: strings, their own order of arguments, and the thousands point.
    app.relaunch("--locale", "de_DE")
    app.wait_text("Neues Spiel")
    app.wait_text("PUNKTE")
    app.wait_text(re.compile(r'^0 Züge in "Last Gasp"$'))
    app.expect(label(app, "score") == "1.500", "German score " + label(app, "score"))
    app.shot("german")
