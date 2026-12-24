# /// script
# requires-python = ">=3.11"
# ///
"""Profile and A/B-test the startup of the Neovim config.

Usage:
  uv run tests/nvim_perf.py profile [--runs N] [--scenario S ...]
  uv run tests/nvim_perf.py ab [--runs N] [--scenario S ...] [--tui]
                                [--rev REV ...] [--cmd EX ...]

profile  Self time of each sourced script and require() from --startuptime, mean with
         95% CI, next to the same entry under `nvim --clean`.
ab       Runs the working tree and every variant once per round in random order, and
         reports the paired difference variant - working tree (positive = slower) as a
         median with 95% bootstrap CI.
           --rev REV   the config as of a git revision
           --cmd EX    the working tree with an Ex command run before init.lua. It cannot
                       undo what init.lua sets later; compare against a --rev for that
           --tui       measure in a real TUI on a pseudo-terminal: when the file is drawn,
                       and when a key pressed at that moment has been handled

Scenario files are created in a temporary directory. ShaDa and caches go to a temporary
copy as well, so measuring does not touch the editor's history. Each variant gets its own
copy of the data directory, because the config writes files there that depend on the
config itself (the colorscheme compiled by mini.colors) and variants sharing one would
delete each other's.
"""

import argparse
import fcntl
import json
import os
import pty
import random
import re
import select
import shutil
import statistics
import struct
import subprocess
import sys
import tempfile
import termios
import time
from dataclasses import dataclass
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SOURCE = REPO / "dot_config/nvim"
APPNAME = "nvim"
HOME = Path.home()
# File to open, its content, and what the TUI waits for on screen (the intro screen when no file).
SCENARIOS = {
    "none": (None, None, b"NVIM v"),
    "markdown": ("t.md", "# zzmarker\n\nSome text.\n", b"zzmarker"),
    "lua": ("t.lua", "-- zzmarker\nlocal t = {}\nprint(t)\n", b"zzmarker"),
    "python": ("t.py", "# zzmarker\nimport os\nprint(os)\n", b"zzmarker"),
}
ENTRY = re.compile(r"\s*[\d.]+\s+[\d.]+\s+([\d.]+): (.*)")
PHASE = re.compile(r"\s*[\d.]+\s+([\d.]+): (.*)")
# Nvim queries the terminal at startup and waits about 100 ms for answers that a
# pseudo-terminal never sends, so answer them the way a real terminal does.
TERMINAL_REPLIES = [
    (b"\x1b[?u", b"\x1b[?0u"),
    (b"\x1b]11;?\x07", b"\x1b]11;rgb:0000/0000/0000\x07"),
    (b"\x1b[5n", b"\x1b[0n"),
    (b"\x1b[c", b"\x1b[?62;22c"),
] + [(f"\x1b[?{mode}$p".encode(), f"\x1b[?{mode};0$y".encode()) for mode in (69, 2026, 2027, 2031, 2048)]
# The probe's output differs from what is typed, so seeing it means the key was handled.
PROBE, PROBE_DONE = b":echo 'zz'.'ok'\r", b"zzok"


@dataclass
class Variant:
    name: str
    config_home: Path
    data_home: Path
    args: list[str]
    clean: bool = False

    def command(self, *extra: str) -> list[str]:
        return ["nvim", "-n", *(["--clean"] if self.clean else []), *self.args, *extra]

    def env(self, work: Path) -> dict[str, str]:
        env = dict(os.environ, XDG_STATE_HOME=str(work / "state"), XDG_CACHE_HOME=str(work / "cache"))
        if not self.clean:
            env.update(NVIM_APPNAME=APPNAME, XDG_CONFIG_HOME=str(self.config_home), XDG_DATA_HOME=str(self.data_home))
        return env


def prepare(work: Path, revs: list[str], cmds: list[str]) -> list[Variant]:
    shada = HOME / ".local/state" / APPNAME / "shada/main.shada"
    if shada.exists():
        (work / "state" / APPNAME / "shada").mkdir(parents=True)
        shutil.copy(shada, work / "state" / APPNAME / "shada/main.shada")

    def data_home(name: str, config: Path) -> Path:
        target = work / "data" / name / APPNAME
        # Extra plugins trigger vim.pack lock repair on older revisions.
        lock = config / APPNAME / "nvim-pack-lock.json"
        plugins = json.loads(lock.read_text())["plugins"]

        def ignore(path, names):
            return set(names) - plugins.keys() if Path(path).parts[-3:] == ("pack", "core", "opt") else set()

        shutil.copytree(HOME / ".local/share" / APPNAME, target, symlinks=True, ignore=ignore)
        return target.parent

    def config_home(name: str) -> Path:
        path = work / "config" / name
        path.mkdir(parents=True)
        return path

    def deploy(home: Path) -> None:
        # Neovim does not load exact_plugin/; chezmoi drops the attribute when it deploys the config.
        for path in (home / APPNAME).glob("exact_*"):
            path.rename(path.with_name(path.name.removeprefix("exact_")))

    base = config_home("work")
    shutil.copytree(SOURCE, base / APPNAME)
    deploy(base)
    variants = [Variant("work", base, data_home("work", base), [])]
    for i, rev in enumerate(revs):
        home = config_home(f"rev{i}")
        (home / APPNAME).mkdir()
        tree = f"{rev}:{SOURCE.relative_to(REPO)}"
        archive = subprocess.run(["git", "-C", str(REPO), "archive", tree], capture_output=True, check=True).stdout
        subprocess.run(["tar", "-x", "-C", str(home / APPNAME)], input=archive, check=True)
        deploy(home)
        variants.append(Variant(f"rev {rev}", home, data_home(f"rev{i}", home), []))
    for i, cmd in enumerate(cmds):
        variants.append(Variant(f"cmd {cmd}", base, data_home(f"cmd{i}", base), ["--cmd", cmd]))
    return variants


def scenario_args(work: Path, scenario: str) -> list[str]:
    name, text, _ = SCENARIOS[scenario]
    if name is None:
        return []
    (work / "files" / name).write_text(text)
    return [name]


def check_quiet(variant: Variant, work: Path, files: list[str]) -> None:
    result = subprocess.run(
        variant.command("--headless", *files, "+qa!"),
        env=variant.env(work), cwd=work / "files", capture_output=True, text=True, timeout=60,
    )
    if output := (result.stdout + result.stderr).strip():
        sys.exit(f"{variant.name}: startup output\n{output}")


def headless(variant: Variant, work: Path, files: list[str]) -> dict:
    log = work / "startuptime.log"
    log.unlink(missing_ok=True)
    start = time.perf_counter()
    subprocess.run(
        variant.command("--headless", "--startuptime", str(log), *files, "+qa!"),
        env=variant.env(work), cwd=work / "files", capture_output=True, check=True, timeout=60,
    )
    wall = (time.perf_counter() - start) * 1000
    entries: dict[str, float] = {}
    started = 0.0
    for line in log.read_text().splitlines():
        if "NVIM STARTED" in line:
            started = float(line.split()[0])
        elif m := ENTRY.match(line):
            name = shorten(m.group(2))
            entries[name] = entries.get(name, 0.0) + float(m.group(1))
        elif m := PHASE.match(line):
            entries["[phase] " + m.group(2)] = float(m.group(1))
    return {"wall": wall, "startup": started, "entries": entries}


def tui(variant: Variant, work: Path, files: list[str], marker: bytes) -> dict:
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
    os.set_blocking(master, False)
    start = time.perf_counter()
    proc = subprocess.Popen(
        variant.command(*files), stdin=slave, stdout=slave, stderr=slave,
        env=dict(variant.env(work), TERM="xterm-256color"), cwd=work / "files", start_new_session=True,
    )
    os.close(slave)
    output, drawn, handled, probe_from = b"", None, None, None
    try:
        while handled is None:
            if time.perf_counter() - start > 10:
                raise RuntimeError(f"{variant.name}: TUI did not draw {marker!r} and answer the probe in 10 s")
            if not select.select([master], [], [], 0.05)[0]:
                continue
            chunk = os.read(master, 65536)
            output += chunk
            for query, reply in TERMINAL_REPLIES:
                if query in chunk:
                    os.write(master, reply)
            now = time.perf_counter()
            if drawn is None and marker in output:
                drawn, probe_from = now, len(output)
                os.write(master, PROBE)
            if probe_from is not None and PROBE_DONE in output[probe_from:]:
                handled = now
    finally:
        os.write(master, b"\x1b:qa!\r")
        # Neovim waits up to a second for another device query on exit.
        deadline = time.monotonic() + 0.1
        while time.monotonic() < deadline and select.select([master], [], [], 0.05)[0]:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                break  # Linux PTYs return EIO when the slave closes.
            if not chunk:
                break
            if b"\x1b[c" in chunk:
                os.write(master, b"\x1b[?62;22c")
                break
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
        os.close(master)
    return {"draw": (drawn - start) * 1000, "input": (handled - start) * 1000}


def shorten(name: str) -> str:
    name = re.sub(r" called at .*", "", name)
    name = name.replace(str(SOURCE) + "/", "config/")
    name = re.sub(r".*/share/nvim/runtime/", "runtime/", name)
    return re.sub(r".*/site/pack/core/opt/", "plugin/", name)


def ci(values: list[float], stat=statistics.median, n: int = 2000) -> tuple[float, float, float]:
    boots = sorted(stat(random.choices(values, k=len(values))) for _ in range(n))
    return stat(values), boots[int(n * 0.025)], boots[int(n * 0.975)]


def rounds(variants: list[Variant], runs: int, measure) -> dict[str, list[dict]]:
    results: dict[str, list[dict]] = {v.name: [] for v in variants}
    for v in variants:
        measure(v)  # warm the loader cache and generated files before timing
    for _ in range(runs):
        order = variants[:]
        random.shuffle(order)
        for v in order:
            results[v.name].append(measure(v))
    return results


def profile(args, work: Path) -> None:
    clean = Variant("clean", work, work, [], clean=True)
    variants = prepare(work, [], [])[:1] + [clean]
    for scenario in args.scenario:
        files = scenario_args(work, scenario)
        for v in variants:
            check_quiet(v, work, files)
        results = rounds(variants, args.runs, lambda v: headless(v, work, files))
        print(f"== {scenario}: {args.runs} runs each, interleaved with --clean")
        for v in variants:
            for key in ("wall", "startup"):
                m, lo, hi = ci([r[key] for r in results[v.name]])
                print(f"  {v.name:5} {key:7} median {m:6.2f} ms [{lo:6.2f}, {hi:6.2f}]")
        names = set().union(*(r["entries"] for r in results["work"]))
        rows = []
        for name in names:
            m, lo, hi = ci([r["entries"].get(name, 0.0) for r in results["work"]], statistics.mean)
            rows.append((m, lo, hi, statistics.mean(r["entries"].get(name, 0.0) for r in results["clean"]), name))
        print(f"  {'self ms, mean [95% CI]':>24}  {'clean':>6}  entry")
        for m, lo, hi, clean_mean, name in sorted(rows, reverse=True)[: args.top]:
            print(f"  {m:6.3f} [{lo:6.3f}, {hi:6.3f}]  {clean_mean:6.3f}  {name}")


def ab(args, work: Path) -> None:
    if not args.rev and not args.cmd:
        sys.exit("ab: give at least one --rev or --cmd")
    variants = prepare(work, args.rev, args.cmd)
    for scenario in args.scenario:
        files = scenario_args(work, scenario)
        for v in variants:
            check_quiet(v, work, files)
        if args.tui:
            marker = SCENARIOS[scenario][2]
            results = rounds(variants, args.runs, lambda v: tui(v, work, files, marker))
            keys = ("draw", "input")
        else:
            results = rounds(variants, args.runs, lambda v: headless(v, work, files))
            keys = ("wall", "startup")
        print(f"== {scenario}: {args.runs} rounds, {'TUI' if args.tui else 'headless'}, variant - work (+ = slower)")
        base = results["work"]
        for key in keys:
            m, lo, hi = ci([r[key] for r in base])
            print(f"  {'work':24} {key:7} median {m:6.2f} ms [{lo:6.2f}, {hi:6.2f}]")
        for v in variants[1:]:
            for key in keys:
                diff = [r[key] - b[key] for r, b in zip(results[v.name], base)]
                m, lo, hi = ci(diff)
                print(f"  {v.name[:24]:24} {key:7} {m:+7.2f} ms [{lo:+6.2f}, {hi:+6.2f}]")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("profile", "ab"):
        p = sub.add_parser(name)
        p.add_argument("--runs", type=int, default=200 if name == "ab" else 300)
        p.add_argument("--scenario", nargs="+", choices=SCENARIOS, default=list(SCENARIOS))
    sub.choices["profile"].add_argument("--top", type=int, default=25)
    sub.choices["ab"].add_argument("--rev", action="append", default=[])
    sub.choices["ab"].add_argument("--cmd", action="append", default=[])
    sub.choices["ab"].add_argument("--tui", action="store_true")
    args = parser.parse_args()
    # Not /tmp: on tmpfs fsync costs nothing, which would hide the cost of writing ShaDa on exit.
    with tempfile.TemporaryDirectory(prefix="nvim-perf-", dir=HOME / ".cache") as tmp:
        work = Path(tmp)
        (work / "files").mkdir()
        (profile if args.command == "profile" else ab)(args, work)
    return 0


if __name__ == "__main__":
    sys.exit(main())
