#!/usr/bin/env python3
"""Prepare a WorkspaceMenu release the way AGENTS.md "Releases" describes.

  pending            exit 0 and print the number of Unreleased lines if there are any, else exit 1
  version            print the version in Info.plist
  prepare --bump B   bump Info.plist (B = patch, minor or major), move both Unreleased sections under
                     the new version, update the version in the READMEs; print the new version
  notes VERSION      print bilingual release notes built from that version's CHANGELOG sections

It only edits text files. It never builds, signs or runs anything.
"""
import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PLIST = "WorkspaceMenu/Info.plist"
# Files that show the current version (AGENTS.md: git grep the old version, minus CHANGELOG,
# Vendor and the fixed numbers in tests/UpdateTests.swift).
VERSION_FILES = ["README.md", "README.zh-CN.md", "CONTRIBUTING.md", "integrations/README.md",
                 "docs/design/ui-2.md"]
EN_HEAD, ZH_HEAD = "### Unreleased", "### 未发布"
REPO = "cliecy/WorkspaceMenu"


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


def pending(root=ROOT):
    en, zh = unreleased(read(root, "CHANGELOG.md"))
    return len([l for l in (en + "\n" + zh).splitlines() if l.lstrip().startswith("- ")])


def prepare(root, bump):
    plist = read(root, PLIST)
    old = plist_value(plist, "CFBundleShortVersionString")
    build = int(plist_value(plist, "CFBundleVersion"))
    new = next_version(old, bump)

    changelog = read(root, "CHANGELOG.md")
    en, zh = unreleased(changelog)
    if not en or not zh:
        raise SystemExit("Both Unreleased sections need entries before a release.")
    # Chinese first so the English offsets stay valid.
    for head, body in ((ZH_HEAD, zh), (EN_HEAD, en)):
        a, b = section(changelog, head)
        changelog = changelog[:a] + f"\n### v{new}\n\n{body}\n\n" + changelog[b:]
    write(root, "CHANGELOG.md", changelog)

    plist = set_plist_value(plist, "CFBundleShortVersionString", new)
    plist = set_plist_value(plist, "CFBundleVersion", str(build + 1))
    write(root, PLIST, plist)

    pattern = re.compile(r"(?<![\d.])%s(?![\d])" % re.escape(old))
    for rel in VERSION_FILES:
        if (root / rel).exists():
            write(root, rel, pattern.sub(new, read(root, rel)))
    return new


def notes(root, version):
    en, zh = version_section(read(root, "CHANGELOG.md"), version)
    zip_name = f"WorkspaceMenu-{version}-macOS-universal.zip"
    return f"""## WorkspaceMenu {version}

### What's new

{en}

### Upgrade notes

- Requires macOS 14 or later on Apple silicon or Intel. Anything that changes for your settings, shortcuts or window behaviour is listed above; everything else, including your AeroSpace configuration, stays the same.
- The app is **self-signed and not notarized by Apple**. It keeps the signing identity introduced in 1.3.2, so Accessibility normally stays enabled. If window control stops working, quit WorkspaceMenu, remove and re-add it under **System Settings → Privacy & Security → Accessibility**, enable it and reopen. On first launch, if macOS cannot verify the developer, follow [Apple’s Open Anyway instructions](https://support.apple.com/en-us/102445). Stop if verification fails or macOS reports damage or malware.
- Homebrew: run `brew update && brew upgrade --cask cliecy/tap/workspacemenu`. WorkspaceMenu can stay open: Homebrew quits it and opens it again after the upgrade. If it says the app did not quit, quit it and open it again yourself.

---

### 更新内容

{zh}

### 升级说明

- 需要 macOS 14 或更高版本，支持 Apple 芯片和 Intel。偏好、快捷键和窗口行为如有变化，都写在上面；其余（包括 AeroSpace 配置）保持不变。
- 本版使用**自签证书，未经 Apple 公证**，沿用 1.3.2 起的签名身份，辅助功能授权通常会保留。如果无法控制窗口，请退出 WorkspaceMenu，在「系统设置 → 隐私与安全性 → 辅助功能」移除旧条目，再添加并启用，重新打开应用。首次打开时若 macOS 无法验证开发者，请先确认下载来源可信，再按 [Apple 官方说明](https://support.apple.com/zh-cn/102445)选择「仍要打开」。校验失败或提示损坏、恶意软件时，请停止安装。
- Homebrew：运行 `brew update && brew upgrade --cask cliecy/tap/workspacemenu`。WorkspaceMenu 可以开着，Homebrew 会先退出它，升级后再打开。如果提示没能退出，请自己退出再打开。

### Manual install · 手动安装

Download both files to Downloads and check the archive before unzipping. 将 ZIP 和对应的 .sha256 文件保存到「下载」文件夹，解压前在终端运行以下命令。

```sh
cd "$HOME/Downloads"
shasum -a 256 -c {zip_name}.sha256
```

After `OK`, quit WorkspaceMenu, unzip and replace the app in Applications, then reopen it. 看到 `OK` 后退出应用，解压并替换「应用程序」中的 WorkspaceMenu，再打开。

### Verification · 验证

CI ran `make test` (host, engine, handoff and Python tests) and `make package` on the tagged commit. The universal ZIP was checked against the CI checksum, signed offline with the WorkspaceMenu Release Signing identity, and the uploaded file was downloaded again and compared.

CI 在打标签的提交上运行了 `make test`（应用、引擎、交接及 Python 测试）和 `make package`。通用版 ZIP 先与 CI 校验和比对，再离线使用 WorkspaceMenu Release Signing 证书签名，上传后重新下载核对。

[Full changelog · 完整更新日志](https://github.com/{REPO}/blob/v{version}/CHANGELOG.md)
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
