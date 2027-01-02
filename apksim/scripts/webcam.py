#!/usr/bin/env python3
"""This computer's camera, in front of an app's cameras (docs/internals/media.md "Camera").

  scripts/webcam.py [PORT]               for the instance with that control port, or the only one running
  scripts/webcam.py --list               the cameras ffmpeg finds
  scripts/webcam.py --device 1           another than the first: a number or a name (a Mac), /dev/videoN (Linux)
  scripts/webcam.py --file clip.mp4      a video instead, over and over

The app has to be launched with --camera fake and --control. The camera films only while the app has one open, and
`camera off` stops it too. It needs ffmpeg on the PATH. On a Mac the terminal asks for the Camera permission the first
time. apksim itself opens no camera: this program does, and sends the pictures over `camerawatch`. Ctrl-C ends it."""
import argparse
import base64
import os
import shutil
import socket
import subprocess
import sys
import threading

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))


def problem(text):
    sys.exit("webcam: " + text)


def source(args):
    """ffmpeg's arguments for what is filmed."""
    if args.file:
        return ["-re", "-stream_loop", "-1", "-i", args.file]
    if sys.platform == "darwin":
        # Most cameras film at 30 frames a second and refuse ffmpeg's own 29.97.
        return ["-f", "avfoundation", "-framerate", "30", "-i", (args.device or "0") + ":none"]
    device = args.device or next((d for d in (f"/dev/video{i}" for i in range(10)) if os.path.exists(d)), None)
    if not device:
        problem("no camera: there is no /dev/video0 to 9")
    return ["-f", "v4l2", "-i", device]


def pictures(stream):
    """Each JPEG of ffmpeg's `-f mpjpeg`."""
    while line := stream.readline():
        if line.lower().startswith(b"content-length:"):
            size = int(line.split(b":")[1])
            while stream.readline().strip():
                pass
            picture = stream.read(size)
            if len(picture) < size:
                return
            yield picture


class Webcam:
    def __init__(self, args, out):
        self.args, self.out, self.ffmpeg, self.lock = args, out, None, threading.Lock()

    def say(self, line):
        self.out.write(line.encode() + b"\n")
        self.out.flush()

    def start(self):
        with self.lock:
            if self.ffmpeg:
                return
            self.ffmpeg = subprocess.Popen(
                ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", *source(self.args), "-an", "-vf",
                 f"fps={self.args.fps},scale='min({self.args.width},iw)':-2", "-q:v", "5", "-f", "mpjpeg", "-flush_packets", "1", "pipe:1"],
                stdout=subprocess.PIPE)
            threading.Thread(target=self.film, args=(self.ffmpeg,), daemon=True).start()

    def film(self, ffmpeg):
        for picture in pictures(ffmpeg.stdout):
            line = "frame " + base64.b64encode(picture).decode()
            with self.lock:
                if self.ffmpeg is not ffmpeg:
                    continue  # stop() has said `end`. Read on: ffmpeg cannot end while its pipe is full
                try:
                    self.say(line)
                except OSError:
                    pass  # the app has ended, as main() hears too
        with self.lock:
            if self.ffmpeg is ffmpeg:
                self.ffmpeg = None
                try:
                    self.say("end")
                except OSError:
                    return
                print("webcam: ffmpeg ended; the app sees --camera's own picture until it opens a camera again", file=sys.stderr, flush=True)

    def stop(self):
        with self.lock:
            ffmpeg, self.ffmpeg = self.ffmpeg, None
            if not ffmpeg:
                return
            ffmpeg.terminate()
            try:
                self.say("end")
            except OSError:
                pass
        try:
            ffmpeg.wait(2)
        except subprocess.TimeoutExpired:  # the camera must not stay on
            ffmpeg.kill()
            ffmpeg.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("port", nargs="?", type=int)
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--device")
    parser.add_argument("--file")
    parser.add_argument("--fps", type=int, default=30)
    parser.add_argument("--width", type=int, default=1280, help="at most this wide (1280)")
    args = parser.parse_args()
    if not shutil.which("ffmpeg"):
        problem("it needs ffmpeg on the PATH")
    if args.list:
        if sys.platform == "darwin":
            subprocess.run(["ffmpeg", "-hide_banner", "-f", "avfoundation", "-list_devices", "true", "-i", ""])
        else:
            print("\n".join(d for d in (f"/dev/video{i}" for i in range(10)) if os.path.exists(d)) or "none")
        return
    if args.port is None:
        import ctl
        found = ctl.instances()
        if len(found) != 1:
            problem("no instance with --control is running" if not found else "several are running; name a port: " + ", ".join(f"{p[1]} ({p[2]})" for p in found))
        args.port = found[0][1]
    if not args.file:
        source(args)  # says now that there is no camera, not when the app opens one
    try:
        connection = socket.create_connection(("127.0.0.1", args.port), 10)
    except OSError as e:
        problem(f"port {args.port}: {e.strerror or e}")
    connection.settimeout(None)
    lines = connection.makefile("rb")
    webcam = Webcam(args, connection.makefile("wb"))
    token = os.environ.get("APKSIM_CONTROL_TOKEN_FILE")
    if token:
        with open(token) as f:
            webcam.say("auth " + f.read().strip())
        if (answer := lines.readline().decode().strip()) != "ok":
            problem(answer.removeprefix("error: ") or "the instance hung up")
    webcam.say("camerawatch")
    answer = lines.readline().decode().strip()
    if answer != "ok camerawatch":
        problem(answer.removeprefix("error: ") or "the instance hung up")
    print("webcam: waiting for the app to open a camera", file=sys.stderr, flush=True)
    try:
        for line in lines:
            line = line.decode(errors="replace").strip()
            if line.startswith("camera open"):
                print("webcam: filming", file=sys.stderr, flush=True)
                webcam.start()
            elif line == "camera idle":
                webcam.stop()
                print("webcam: not filming", file=sys.stderr, flush=True)
            else:
                print("webcam: " + line, file=sys.stderr, flush=True)
    except (KeyboardInterrupt, OSError):
        pass
    finally:
        webcam.stop()


if __name__ == "__main__":
    main()
