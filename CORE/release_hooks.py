"""Release hooks of Lynx-MEGA65 for the generic make_release.py (a copy of the one of C64MEGA65).

make_release.py imports this module when present. The release policy is in CORE/release.toml;
the hooks do what the toml cannot express:

  validate(ctx)       before the release folder is written: CFG_FILE in CORE/vhdl/config.vhd
                      and shell_config.filename in CORE/release.toml must name the same file
                      (as C64MEGA65's guard), and doc/release-README.md must exist.
  after_package(ctx)  after the standard packaging: the standalone README.md for Filehost users
                      (doc/release-README.md), the empty savestates file states.sav (512 KB of
                      zeros: four empty slots), the check of the release folder (exactly the
                      expected files: never the boot ROM, a cartridge or anything else) and
                      the ZIP <file_base>-<version>.zip next to the release folder, read back
                      and checked the same way.

The pure functions (cfg_name_problems, expected_names, release_problems) are also run by
CORE/m2m-rom/tests/release_test.py.

done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
"""

import re
import zipfile
from pathlib import Path

STATES_BYTES = 524288          # 4 slots of 128 KB (ss_file.vhd); a blank file = four empty slots
RELEASE_README = Path("doc") / "release-README.md"

# Extensions that must never be in a release: the boot ROM (lynxboot.img, boot.rom), ROM
# images, cartridges (.lnx, .lyx; also the test cartridge lynxtest.lnx), homebrew (.o),
# archives, pictures. Everything else that is not a release file is refused too.
FORBIDDEN_EXT = (".img", ".rom", ".bin", ".lnx", ".lyx", ".o", ".zip", ".hex", ".png", ".jpg")

_CFG_FILE_RE = re.compile(r"constant\s+CFG_FILE\s*:\s*string\s*:=\s*(?P<rhs>[^;]+);")


def cfg_name_problems(config_text, version, toml_filename):
    """CFG_FILE of config.vhd against shell_config.filename of release.toml; [] if they agree."""
    match = _CFG_FILE_RE.search(config_text)
    if not match:
        return ["no `constant CFG_FILE : string := ...;` in CORE/vhdl/config.vhd"]
    rhs = re.sub(r"\s+", " ", match.group("rhs").strip())
    want = '"/lynx/lynxmega65-" & CORE_VERSION & ".cfg"'
    if rhs != want:
        return ["CFG_FILE is %s, expected %s (update this guard and release.toml together)"
                % (rhs, want)]
    core_name = "lynxmega65-%s.cfg" % version
    toml_name = toml_filename.format(version=version, file_base="", display_name="", rev="",
                                     rev_lower="")
    if toml_name != core_name:
        return ["the core opens /lynx/%s, release.toml ships %s" % (core_name, toml_name)]
    return []


def expected_names(file_base, version, targets):
    """The exact file list of a release folder."""
    names = {"lynxmega65-%s.cfg" % version, "VERSIONS.md", "README.md", "states.sav"}
    for rev in targets:
        names.add("%s-%s-%s.bit" % (file_base, version, rev))
        names.add("%s-%s-%s.cor" % (file_base, version, rev))
    return names


def release_problems(names, file_base, version, targets):
    """The problems of a release file list (names relative to the release folder); [] if none."""
    problems = []
    for name in sorted(names):
        base = name.rsplit("/", 1)[-1].lower()
        if "/" in name:
            problems.append("a subfolder in the release: %s" % name)
        if base.endswith(FORBIDDEN_EXT):
            problems.append("must never be in a release: %s" % name)
    want = expected_names(file_base, version, targets)
    for name in sorted(set(names) - want):
        problems.append("not a release file: %s" % name)
    for name in sorted(want - set(names)):
        problems.append("missing: %s" % name)
    return problems


def validate(ctx):
    """Before the release folder is written."""
    if ctx.config.shell_config_enabled:
        text = (ctx.repo / "CORE" / "vhdl" / "config.vhd").read_text(encoding="utf-8",
                                                                     errors="replace")
        problems = cfg_name_problems(text, ctx.version, ctx.config.shell_config_filename)
        if problems:
            raise ValueError("; ".join(problems))
    if not (ctx.repo / RELEASE_README).is_file():
        raise ValueError("%s is missing (the README.md of the release)" % RELEASE_README)
    return None


def after_package(ctx):
    """The extras, the check of the folder and the ZIP; returns their paths."""
    out = ctx.out
    zip_path = out.parent / (out.name + ".zip")
    if zip_path.exists():                       # a failed run leaves no ZIP of an earlier one
        zip_path.unlink()
    readme = out / "README.md"
    ctx.copy_preserving_timestamps(ctx.repo / RELEASE_README, readme)
    states = out / "states.sav"
    states.write_bytes(bytes(STATES_BYTES))

    names = sorted(p.name if p.is_file() else p.name + "/" for p in out.iterdir())
    problems = release_problems(names, ctx.config.file_base, ctx.version, ctx.targets)
    if problems:
        raise ValueError("release folder %s: %s" % (out, "; ".join(problems)))

    folder = out.name
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as z:
        for name in names:
            z.write(out / name, folder + "/" + name)
    with zipfile.ZipFile(zip_path) as z:
        entries = z.namelist()
        bad = z.testzip()
    if bad is not None:
        raise ValueError("%s: CRC error in %s" % (zip_path, bad))
    outside = [e for e in entries if not e.startswith(folder + "/")]
    if outside:
        raise ValueError("%s: entries outside %s/: %s" % (zip_path, folder, outside))
    problems = release_problems([e[len(folder) + 1:] for e in entries], ctx.config.file_base,
                                ctx.version, ctx.targets)
    if problems:
        raise ValueError("%s: %s" % (zip_path, "; ".join(problems)))
    return [readme, states, zip_path]
