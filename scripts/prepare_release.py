#!/usr/bin/env python3
"""Prepare a WorkspaceMenu release the way AGENTS.md "Releases" describes.

  pending            exit 0 and print the number of Unreleased lines if there are any, else exit 1
  version            print the version in Info.plist
  prepare --bump B   bump Info.plist (B = patch, minor or major), move both Unreleased sections under
                     the new version, update the version in the READMEs; print the new version
  notes VERSION      print bilingual release notes built from that version's CHANGELOG sections; for a test
                     version (X.Y.Z-beta.N) from the Unreleased sections of CHANGELOG-3.0.md

The notes for 3.0 collect in CHANGELOG-3.0.md. `prepare --bump major` moves them into CHANGELOG.md with 3.0.0.
It only edits text files. It never builds, signs or runs anything.
"""
import argparse
import re
import sys
from pathlib import Path

import release_plan

ROOT = Path(__file__).resolve().parents[1]
PLIST = "WorkspaceMenu/Info.plist"
# Files that show the current version (AGENTS.md: git grep the old version, minus CHANGELOG,
# Vendor and the fixed numbers in tests/UpdateTests.swift).
VERSION_FILES = ["README.md", "README.zh-CN.md", "CONTRIBUTING.md", "integrations/README.md",
                 "docs/design/ui-2.md"]
CHANGELOG_3 = "CHANGELOG-3.0.md"
EN_HEAD, ZH_HEAD = "### Unreleased", "### 未发布"
REPO = "cliecy/WorkspaceMenu"
OLDER = f"https://github.com/{REPO}/releases?q=v2&expanded=true"


def read(root, rel):
    return (root / rel).read_text(encoding="utf-8")


def write(root, rel, text):
    (root / rel).write_text(text, encoding="utf-8")


def plist_value(text, key):
    m = re.search(r"<key>%s</key>\s*<string>([^<]*)</string>" % re.escape(key), text)
    if not m:
        raise SystemExit(f"{key} not found in {PLIST}")
    return m.group(1)


def set_plist_value(text, key, value):
    return re.sub(r"(<key>%s</key>\s*<string>)[^<]*(</string>)" % re.escape(key),
                  lambda m: m.group(1) + value + m.group(2), text, count=1)


def next_version(version, bump):
    major, minor, patch = (int(x) for x in version.split("."))
    if bump == "patch":
        return f"{major}.{minor}.{patch + 1}"
    if bump == "minor":
        return f"{major}.{minor + 1}.0"
    if bump == "major":
        return f"{major + 1}.0.0"
    raise SystemExit(f"Unknown bump {bump!r}: use patch, minor or major.")


def section(changelog, head):
    """Return (start, end) of the body of the section that begins with `head`."""
    start = changelog.index(head + "\n") + len(head) + 1
    m = re.compile(r"^#{2,3} ", re.M).search(changelog, start)
    return start, (m.start() if m else len(changelog))


def unreleased(changelog):
    out = []
    for head in (EN_HEAD, ZH_HEAD):
        a, b = section(changelog, head)
        out.append(changelog[a:b].strip())
    return out


def version_section(changelog, version):
    """English and Chinese bodies of `### vX.Y.Z` (the Chinese one may say `vX.Y.Z 中文`)."""
    heads = [m for m in re.finditer(r"^### v%s( 中文)?\n" % re.escape(version), changelog, re.M)]
    if len(heads) != 2:
        raise SystemExit(f"Expected v{version} in both parts of CHANGELOG.md, found {len(heads)}")
    bodies = []
    for m in heads:
        nxt = re.compile(r"^#{2,3} ", re.M).search(changelog, m.end())
        bodies.append(changelog[m.end():nxt.start() if nxt else len(changelog)].strip())
    return bodies


def collected(root):
    """Both Unreleased sections, with the notes collected for 3.0 first while that file exists."""
    en, zh = unreleased(read(root, "CHANGELOG.md"))
    if (root / CHANGELOG_3).exists():
        en, zh = (f"{new}\n\n{old}".strip() for new, old in zip(unreleased(read(root, CHANGELOG_3)), (en, zh)))
    return en, zh


def package(version, minimum):
    try:
        return release_plan.package(version, minimum)
    except release_plan.Refused as error:
        raise SystemExit(str(error))


def pending(root=ROOT):
    en, zh = collected(root)
    return len([l for l in (en + "\n" + zh).splitlines() if l.lstrip().startswith("- ")])


def prepare(root, bump):
    plist = read(root, PLIST)
    old = plist_value(plist, "CFBundleShortVersionString")
    build = int(plist_value(plist, "CFBundleVersion"))
    new = next_version(old, bump)
    # Right after `next` is merged, main holds 3.0 code under a 2.x version. Only 3.0.0 can follow.
    package(new, plist_value(plist, "LSMinimumSystemVersion"))

    changelog = read(root, "CHANGELOG.md")
    en, zh = collected(root)
    if not en or not zh:
        raise SystemExit("Both Unreleased sections need entries before a release.")
    # Chinese first so the English offsets stay valid.
    for head, body in ((ZH_HEAD, zh), (EN_HEAD, en)):
        a, b = section(changelog, head)
        changelog = changelog[:a] + f"\n### v{new}\n\n{body}\n\n" + changelog[b:]
    write(root, "CHANGELOG.md", changelog)
    (root / CHANGELOG_3).unlink(missing_ok=True)

    plist = set_plist_value(plist, "CFBundleShortVersionString", new)
    plist = set_plist_value(plist, "CFBundleVersion", str(build + 1))
    write(root, PLIST, plist)

    pattern = re.compile(r"(?<![\d.])%s(?![\d])" % re.escape(old))
    for rel in VERSION_FILES:
        if (root / rel).exists():
            write(root, rel, pattern.sub(new, read(root, rel)))
    return new


# Said once, in the notes of 3.0.0: what the tests cover but hardly anyone has used yet.
NEW_IN_3_0_0 = """
**Three things are new and have hardly been used on a real Mac:** the new settings for mouse buttons (any key, Hold and move), trackpad gestures, and the rule for direction keys across displays. The automatic tests cover them. Please [tell us](https://github.com/%(repo)s/issues) when something is off.

**有三项是全新的，还几乎没有在真实的 Mac 上用过：**鼠标按键的新设置（任意按键、“按住并移动”）、触控板手势，以及方向键跨显示器的规则。自动测试覆盖了它们。如果发现哪里不对，请[告诉我们](https://github.com/%(repo)s/issues)。
""" % {"repo": REPO}


def notes(root, version):
    major, _, _, beta = release_plan.parse(version)
    minimum = plist_value(read(root, PLIST), "LSMinimumSystemVersion")
    zip_name = package(version, minimum)[1]
    if beta:
        en, zh = unreleased(read(root, CHANGELOG_3))
        if not en or not zh:
            raise SystemExit(f"Both Unreleased sections of {CHANGELOG_3} need entries before a test version.")
        return beta_notes(version, minimum, zip_name, en, zh)
    en, zh = version_section(read(root, "CHANGELOG.md"), version)
    if major < 3:
        needs_en, needs_zh = "macOS 14 or later on Apple silicon or Intel", "macOS 14 或更高版本，支持 Apple 芯片和 Intel"
        older_en = older_zh = ""
        built_en, built_zh = "universal ZIP", "通用版 ZIP"
        # As in the copy on release/2.x, which writes the notes of version 2.
        brew_en = "Homebrew: quit the app, then run `brew update && brew upgrade --cask cliecy/tap/workspacemenu`."
        brew_zh = "Homebrew：先退出应用，再运行 `brew update && brew upgrade --cask cliecy/tap/workspacemenu`。"
    else:
        needs_en, needs_zh = f"macOS {minimum} or later on Apple silicon", f"macOS {minimum} 或更高版本和 Apple 芯片"
        older_en = f"**On an Intel Mac or an older macOS, stay on version 2.** It keeps getting fixes: [releases of version 2]({OLDER}).\n\n"
        older_zh = f"**Intel Mac 或更旧的 macOS 请继续使用版本 2**，它会继续得到修复：[版本 2 的发布页]({OLDER})。\n\n"
        built_en, built_zh = "ZIP", "ZIP"
        brew_en = "Homebrew offers this version once it is no longer marked as a pre-release. Then run `brew update && brew upgrade --cask cliecy/tap/workspacemenu`." \
                  " WorkspaceMenu can stay open: Homebrew quits it and opens it again after the upgrade. If it says the app did not quit, quit it and open it again yourself."
        brew_zh = "Homebrew 会在本版不再标为预发布（Pre-release）后提供它。到时运行 `brew update && brew upgrade --cask cliecy/tap/workspacemenu`。" \
                  "WorkspaceMenu 可以开着，Homebrew 会先退出它，升级后再打开。如果提示没能退出，请自己退出再打开。"
    return f"""## WorkspaceMenu {version}

{older_en}### What's new

{en}

### Upgrade notes

- Requires {needs_en}. Anything that changes for your settings, shortcuts or window behaviour is listed above; everything else, including your AeroSpace configuration, stays the same.
- The app is **self-signed and not notarized by Apple**. It keeps the signing identity introduced in 1.3.2, so Accessibility normally stays enabled. If window control stops working, quit WorkspaceMenu, remove and re-add it under **System Settings → Privacy & Security → Accessibility**, enable it and reopen. On first launch, if macOS cannot verify the developer, follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445). Stop if verification fails or macOS reports damage or malware.
- {brew_en}

---

{older_zh}### 更新内容

{zh}

### 升级说明

- 需要 {needs_zh}。偏好、快捷键和窗口行为如有变化，都写在上面；其余（包括 AeroSpace 配置）保持不变。
- 本版使用**自签证书，未经 Apple 公证**，沿用 1.3.2 起的签名身份，辅助功能授权通常会保留。如果无法控制窗口，请退出 WorkspaceMenu，在「系统设置 → 隐私与安全性 → 辅助功能」移除旧条目，再添加并启用，重新打开应用。首次打开时若 macOS 无法验证开发者，请先确认下载来源可信，再按 [Apple 官方说明](https://support.apple.com/zh-cn/102445)选择「仍要打开」。校验失败或提示损坏、恶意软件时，请停止安装。
- {brew_zh}

### Manual install · 手动安装

Download both files to Downloads and check the archive before unzipping. 将 ZIP 和对应的 .sha256 文件保存到「下载」文件夹，解压前在终端运行以下命令。

```sh
cd "$HOME/Downloads"
shasum -a 256 -c {zip_name}.sha256
```

After `OK`, quit WorkspaceMenu, unzip and replace the app in Applications, then reopen it. 看到 `OK` 后退出应用，解压并替换「应用程序」中的 WorkspaceMenu，再打开。

### Verification · 验证

CI ran `make test` (host, engine, handoff and Python tests) and `make package` on the tagged commit. The {built_en} was checked against the CI checksum, signed offline with the WorkspaceMenu Release Signing identity, and the uploaded file was downloaded again and compared.

CI 在打标签的提交上运行了 `make test`（应用、引擎、交接及 Python 测试）和 `make package`。{built_zh} 先与 CI 校验和比对，再离线使用 WorkspaceMenu Release Signing 证书签名，上传后重新下载核对。
{NEW_IN_3_0_0 if version == "3.0.0" else ""}
[Full changelog · 完整更新日志](https://github.com/{REPO}/blob/v{version}/CHANGELOG.md)
"""


def beta_notes(version, minimum, zip_name, en, zh):
    return f"""## WorkspaceMenu {version}

**A test version for people who want to try 3.0 early.** It needs macOS {minimum} or later and Apple silicon. Things can still break. Its update check tells you about the next test version and about 3.0.0. Copies of version 2 and Homebrew do not offer it. To go back, quit WorkspaceMenu and replace it with the newest [release of version 2]({OLDER}).

**If you installed WorkspaceMenu with Homebrew**, run `brew pin --cask cliecy/tap/workspacemenu` first. Otherwise the next `brew upgrade` puts version 2 back in place of the test version. To let Homebrew update it again, run `brew unpin --cask cliecy/tap/workspacemenu`.

### New in 3.0 so far

{en}

---

**给想提前试用 3.0 的人的测试版。**需要 macOS {minimum} 或更高版本和 Apple 芯片，仍可能出问题。它的检查更新会告诉你下一个测试版和 3.0.0 正式版。版本 2 的检查更新和 Homebrew 都不会提供它。想换回去时，退出 WorkspaceMenu，用最新的[版本 2]({OLDER}) 替换即可。

**如果你是用 Homebrew 安装的**，请先运行 `brew pin --cask cliecy/tap/workspacemenu`，否则下一次 `brew upgrade` 会用版本 2 换掉测试版。想让 Homebrew 重新更新它时，运行 `brew unpin --cask cliecy/tap/workspacemenu`。

### 3.0 目前的新内容

{zh}

### Install · 安装

Download both files to Downloads and check the archive before unzipping. 将 ZIP 和对应的 .sha256 文件保存到「下载」文件夹，解压前在终端运行以下命令。

```sh
cd "$HOME/Downloads"
shasum -a 256 -c {zip_name}.sha256
```

After `OK`, quit WorkspaceMenu, unzip and replace the app in Applications, then reopen it. The app is **self-signed and not notarized by Apple**, with the same signing identity as version 2, so Accessibility normally stays enabled. If macOS cannot verify the developer, follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445).

看到 `OK` 后退出应用，解压并替换「应用程序」中的 WorkspaceMenu，再打开。本版使用**自签证书，未经 Apple 公证**，签名身份与版本 2 相同，辅助功能授权通常会保留。若 macOS 无法验证开发者，请按 [Apple 官方说明](https://support.apple.com/zh-cn/102445)选择「仍要打开」。
"""


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--root", type=Path, default=ROOT)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("pending")
    sub.add_parser("version")
    pp = sub.add_parser("prepare")
    pp.add_argument("--bump", choices=["patch", "minor", "major"], default="patch")
    pn = sub.add_parser("notes")
    pn.add_argument("version")
    args = p.parse_args(argv)

    if args.cmd == "pending":
        n = pending(args.root)
        print(n)
        return 0 if n else 1
    if args.cmd == "version":
        print(plist_value(read(args.root, PLIST), "CFBundleShortVersionString"))
    elif args.cmd == "prepare":
        print(prepare(args.root, args.bump))
    elif args.cmd == "notes":
        sys.stdout.write(notes(args.root, args.version.lstrip("v")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
