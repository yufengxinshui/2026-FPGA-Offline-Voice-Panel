#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""按 BRICS2026-ST-153 作品提交指引（FPGA 模块）打包「项目设计资料压缩包」。

打包内容：
  - 全套赛题设计说明书（08_submission/设计说明书_*.md / .docx）
  - 项目功能完成情况演示视频（08_submission/演示视频/*.mp4 等，存在才打）
  - 全套 RTL 代码（01_rtl/）、仿真脚本（02_sim/）、约束文件（03_constr/）
  - 附录：00_doc/ 设计文档
用法：python 99_script/make_submission_pack.py
产物：08_submission/dist/r17.15_项目设计资料.zip（标准 ZIP，可改名带版本）
"""
import glob
import os
import sys
import zipfile

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SUB = os.path.join(BASE, "08_submission")
DIST = os.path.join(SUB, "dist")
ZIP_PATH = os.path.join(DIST, "r17.15_项目设计资料.zip")

VIDEO_EXT = (".mp4", ".mov", ".mkv", ".avi")
SKIP_DIRS = {"__pycache__", ".Xil", "xsim.dir", "04_prj", "05_out", "dist"}


def add_file(zf, path, arcname):
    zf.write(path, arcname, compress_type=zipfile.ZIP_DEFLATED)
    return os.path.getsize(path)


def add_tree(zf, root, arc_root):
    total = 0
    n = 0
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for fn in sorted(filenames):
            fp = os.path.join(dirpath, fn)
            rel = os.path.relpath(fp, root).replace("\\", "/")
            total += add_file(zf, fp, arc_root + "/" + rel)
            n += 1
    return n, total


def main():
    os.makedirs(DIST, exist_ok=True)
    if os.path.exists(ZIP_PATH):
        os.remove(ZIP_PATH)
    report = []
    warnings = []

    with zipfile.ZipFile(ZIP_PATH, "w", zipfile.ZIP_DEFLATED, allowZip64=True) as zf:
        # 1) 设计说明书
        docs = sorted(glob.glob(os.path.join(SUB, "设计说明书_*")))
        if not docs:
            warnings.append("未找到 08_submission/设计说明书_*")
        for p in docs:
            sz = add_file(zf, p, "设计说明书/" + os.path.basename(p))
            report.append(("设计说明书/" + os.path.basename(p), 1, sz))

        # 2) 演示视频
        vdir = os.path.join(SUB, "演示视频")
        vids = []
        if os.path.isdir(vdir):
            vids = [os.path.join(vdir, f) for f in sorted(os.listdir(vdir))
                    if f.lower().endswith(VIDEO_EXT)]
        if vids:
            sz = 0
            for p in vids:
                sz += add_file(zf, p, "演示视频/" + os.path.basename(p))
            report.append(("演示视频/", len(vids), sz))
        else:
            warnings.append("尚未放入演示视频（08_submission/演示视频/*.mp4）——提交前必须补录！")

        # 3) RTL / 仿真 / 约束
        for sub, arc in (("01_rtl", "全套RTL代码/01_rtl"),
                         ("02_sim", "仿真脚本/02_sim"),
                         ("03_constr", "约束文件/03_constr")):
            root = os.path.join(BASE, sub)
            if not os.path.isdir(root):
                warnings.append("缺少目录 " + sub)
                continue
            n, sz = add_tree(zf, root, arc)
            report.append((arc + "/", n, sz))

        # 4) 附录文档（00_doc 文本）
        docroot = os.path.join(BASE, "00_doc")
        if os.path.isdir(docroot):
            n, sz = add_tree(zf, docroot, "附录_设计文档/00_doc")
            report.append(("附录_设计文档/00_doc/", n, sz))

        # 5) 打包清单
        lines = ["文件/目录\t数量\t字节"]
        for name, n, sz in report:
            lines.append("%s\t%d\t%d" % (name, n, sz))
        if warnings:
            lines.append("")
            lines.append("警告：")
            lines.extend(warnings)
        zf.writestr("PACK_INFO.txt", "\n".join(lines) + "\n")

    print("ZIP:", ZIP_PATH)
    for name, n, sz in report:
        print("  %-44s %3d 个文件  %9.1f KB" % (name, n, sz / 1024.0))
    print("  ZIP 总大小: %.2f MB" % (os.path.getsize(ZIP_PATH) / 1048576.0))
    for w in warnings:
        print("[WARN] " + w)
    return 0


if __name__ == "__main__":
    sys.exit(main())
