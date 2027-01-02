#!/usr/bin/env python3
"""The notes popup (.config/nvim/plugin/plan.lua) when a note changes on disk.

  test/plan-note.py [plan.lua]     about 10 seconds; every case at once

Each case drives a real nvim in a terminal of its own, with a temporary HOME.
"""
import concurrent.futures, fcntl, os, pty, shutil, struct, subprocess, sys, tempfile, termios, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NVIM = ROOT + "/.config/nvim"
PLAN = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else NVIM + "/plugin/plan.lua"
OLD, NEW = "# feat/x\n\nold\n", "# feat/x\n\nNEW\n"


class Nvim:
    def __init__(self, home):
        repo = home + "/proj"
        os.makedirs(repo), os.makedirs(home + "/notes")
        subprocess.run(["git", "init", "-qb", "feat/x", repo], check=True)
        open(repo + "/a.txt", "w").write("hello\n")
        open(home + "/init.lua", "w").write(f'dofile("{NVIM}/lua/config/options.lua")\ndofile("{PLAN}")\n')
        self.note, self.sock = home + "/notes/plans/proj/feat-x.md", home + "/s"
        self.env = dict(os.environ, HOME=home, TERM="xterm-256color", NVIM_LOG_FILE=home + "/log",
                        **{f"XDG_{k}_HOME": f"{home}/{k}" for k in ("STATE", "DATA", "CONFIG", "CACHE")})
        self.fd, tty = pty.openpty()
        fcntl.ioctl(tty, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
        self.proc = subprocess.Popen(["nvim", "--clean", "-u", home + "/init.lua", "--listen", self.sock, "a.txt"],
                                     cwd=repo, env=self.env, stdin=tty, stdout=tty, stderr=tty, start_new_session=True)
        os.close(tty)
        threading.Thread(target=self.drain, daemon=True).start()
        end = time.time() + 15
        while self.ex("1") != "1":
            assert time.time() < end, "nvim didn't start"
            time.sleep(0.1)

    def drain(self):
        try:
            while os.read(self.fd, 65536): pass
        except OSError: pass

    def keys(self, keys, wait=0.5):
        os.write(self.fd, keys.encode())
        time.sleep(wait)

    def ex(self, expr):
        try:
            run = subprocess.run(["nvim", "--server", self.sock, "--remote-expr", expr],
                                 capture_output=True, text=True, timeout=4, env=self.env)
        except subprocess.TimeoutExpired:
            return "nvim waits at a prompt"
        return run.stdout if run.returncode == 0 else run.stderr

    def write(self, text, wait=0.0):
        os.makedirs(os.path.dirname(self.note), exist_ok=True)
        open(self.note, "w").write(text)
        time.sleep(wait)

    def disk(self): return open(self.note).read() if os.path.exists(self.note) else None
    def shown(self): return self.ex('join(getline(1,"$"),"\\n")."\\n"')


def same(got, want): assert got == want, f"got {got!r}, wanted {want!r}"
def both(n, *words):
    for text in (n.shown(), n.disk()):
        for word in words: assert text.count(word) == 1, f"{word!r} isn't once in {text!r}"


def changed_while_closed(n):
    n.write(OLD); n.keys(" n"); same(n.shown(), OLD); n.keys("q")
    n.write(NEW); n.keys(" n"); same(n.shown(), NEW); n.keys("q"); same(n.disk(), NEW)

def made_while_closed(n):
    n.keys(" n"); n.keys("q"); same(n.disk(), None)
    n.write(NEW, 1.5); n.keys(" n"); same(n.shown(), NEW)
    n.keys("Gomine\x1b"); same(n.disk(), NEW + "mine\n")

def made_while_open(n):
    n.keys(" n"); n.write(NEW, 1.5); n.keys("Gimine\x1b"); both(n, "NEW", "mine", "# feat/x")

def changed_while_open(n):
    n.write(OLD); n.keys(" n"); n.write(NEW, 1.8); same(n.shown(), NEW); n.keys("q"); same(n.disk(), NEW)

def changed_while_typing(n):
    n.write(OLD); n.keys(" n"); n.keys("Gomine"); n.write("# feat/x\n\nfirst\nold\n"); n.keys(" too\x1b")
    same(n.shown(), "# feat/x\n\nfirst\nold\nmine too\n"); same(n.disk(), n.shown())
    same(n.ex('getline(".")'), "mine too"); n.keys("q"); n.keys(" n"); both(n, "first", "mine too")

def same_line_while_typing(n):
    n.write(OLD); n.keys(" n"); n.keys("GA mine"); n.write(NEW); n.keys("\x1b"); both(n, "old mine", "NEW")

def typing_when_focus_returns(n):
    n.write(OLD); n.keys(" n"); n.keys("Gomine"); n.write("# feat/x\n\nfirst\nold\n"); n.keys("\x1b[O"); n.keys("\x1b[I")
    n.keys(" too\x1b"); both(n, "first", "mine too")

def written_by_hand(n):
    n.write(OLD); n.keys(" n"); n.keys("Gomine\x1b"); n.keys(":w\r"); same(n.disk(), OLD + "mine\n")
    n.write(NEW, 1.8); same(n.shown(), NEW); n.keys("Gomore\x1b"); same(n.disk(), NEW + "more\n")

CASES = [changed_while_closed, made_while_closed, made_while_open, changed_while_open, changed_while_typing,
         same_line_while_typing, typing_when_focus_returns, written_by_hand]


def run(case):
    home, n = os.path.realpath(tempfile.mkdtemp(dir="/tmp", prefix="plan-note-")), None
    try:
        n = Nvim(home)
        case(n)
    except AssertionError as err: return str(err)
    finally:
        if n: n.proc.kill(), n.proc.wait()
        shutil.rmtree(home, ignore_errors=True)


with concurrent.futures.ThreadPoolExecutor(len(CASES)) as pool:
    results = list(pool.map(run, CASES))
for case, err in zip(CASES, results): print("FAIL" if err else "ok  ", case.__name__, err or "")
sys.exit(any(results))
