#!/usr/bin/env python3
"""从主图标 SVG 派生全渠道图标源图（PNG/SVG/ICO），供 flutter_launcher_icons 使用。

主图：assets/gs_reader_icon.svg（水墨风，纸色圆角底 + 远山 + 书卷 + 明月 + 朱砂印章）
变体规则：
  通用  gs_reader_icon_1024.png   圆角透明原样（Android legacy / Windows）
  iOS   gs_reader_icon_ios_1024   满幅方角不透明（iOS 禁透明，系统自裁圆角）
  macOS gs_reader_icon_macos_1024 Big Sur 边距：824/1024 居中（100px 透明边）
  fg    gs_reader_icon_fg_1024    Android 自适应前景：去纸底/去裁剪、远山左右延出+渐变淡出、
                                  明月移入安全区（启动器 mask 会裁边缘），背衬由 background 层提供
  bg    gs_reader_icon_bg_1024    纸色渐变背衬（PIL 生成）

用法：python3 tool/icon/build_variants.py
依赖：macOS qlmanage（渲染 SVG）、Pillow（渐变/缩放/ICO）。改完主 SVG 后重跑本脚本，
     再 dart run flutter_launcher_icons 覆盖各渠道资源。
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MAIN_SVG = os.path.join(ROOT, 'assets', 'gs_reader_icon.svg')
OUT_DIR = os.path.join(ROOT, 'tool', 'icon')
LINUX_ICONS = os.path.join(ROOT, 'linux', 'icons')
TMP = os.path.join(OUT_DIR, '.rendered')

MOON = r'<circle cx="\d+" cy="\d+" r="58"'
MOON_FG = ('<circle cx="716" cy="452" r="58"')  # 自适应前景安全区位置
MOUNTAIN_1_OLD = (
    '<path d="M120,700 C 260,622 360,606 470,654 C 560,692 680,698 800,660\n'
    '             C 874,638 930,650 958,678 L 958,812 L 120,812 Z"')
MOUNTAIN_1_NEW = (
    '<path d="M-60,740 C 260,622 360,606 470,654 C 560,692 680,698 800,660\n'
    '             C 874,638 930,650 1060,700 L 1060,1200 L -60,1200 Z"')
MOUNTAIN_2_OLD = (
    '<path d="M96,738 C 230,668 330,660 440,696 C 540,728 690,730 820,694\n'
    '             C 890,676 940,686 966,708 L 966,840 L 96,840 Z"')
MOUNTAIN_2_NEW = (
    '<path d="M-60,780 C 230,668 330,660 440,696 C 540,728 690,730 820,694\n'
    '             C 890,676 940,686 1060,736 L 1060,1200 L -60,1200 Z"')
FADE_DEFS = (
    '<linearGradient id="mfade1" gradientUnits="userSpaceOnUse" x1="0" y1="600" x2="0" y2="1000">'
    '<stop offset="0" stop-color="#2C2A26" stop-opacity="0.06"/>'
    '<stop offset="1" stop-color="#2C2A26" stop-opacity="0"/></linearGradient>'
    '<linearGradient id="mfade2" gradientUnits="userSpaceOnUse" x1="0" y1="600" x2="0" y2="1000">'
    '<stop offset="0" stop-color="#2C2A26" stop-opacity="0.10"/>'
    '<stop offset="1" stop-color="#2C2A26" stop-opacity="0"/></linearGradient>')

# 自校验用的关键片段（主图维护时若删改需同步更新）
PAPER_BG = '<rect x="0" y="0" width="1024" height="1024" rx="228" fill="url(#paper)"/>'

variants = {}


def wrap(body):
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" '
            'width="1024" height="1024">' + body + '</svg>')


def build():
    src = open(MAIN_SVG, encoding='utf-8').read()
    inner = src.split('>', 1)[1].rsplit('</svg>', 1)[0]
    assert PAPER_BG in inner, '主图纸底 rect 未找到'

    # 1) 通用
    variants['gs_reader_icon.svg'] = inner

    # 2) iOS：满幅方角
    variants['gs_reader_icon_ios.svg'] = inner.replace(
        PAPER_BG, PAPER_BG.replace('rx="228"', 'rx="0"'))

    # 3) macOS：Big Sur 边距
    variants['gs_reader_icon_macos.svg'] = (
        '<g transform="translate(100,100) scale(0.8046875)">' + inner + '</g>')

    # 4) Android 自适应前景
    fg = inner.replace(PAPER_BG + '\n\n', '')
    fg = re.sub(r'<g clip-path="url\(#bgClip\)">', '<g>', fg)
    assert MOUNTAIN_1_OLD in fg and MOUNTAIN_2_OLD in fg, '远山 path 未匹配'
    fg = fg.replace(MOUNTAIN_1_OLD, MOUNTAIN_1_NEW).replace(MOUNTAIN_2_OLD, MOUNTAIN_2_NEW)
    fg = fg.replace('<defs>', '<defs>' + FADE_DEFS)
    fg = fg.replace('fill="#2C2A26" opacity="0.06"', 'fill="url(#mfade1)"')
    fg = fg.replace('fill="#2C2A26" opacity="0.10"', 'fill="url(#mfade2)"')
    # 月亮（fill + stroke 两个 circle）移入安全区
    fg, n = re.subn(MOON, MOON_FG, fg)
    assert n == 2, f'预期替换月亮两个 circle，实得 {n}'
    variants['gs_reader_icon_fg.svg'] = fg


def render():
    os.makedirs(TMP, exist_ok=True)
    for name, body in variants.items():
        path = os.path.join(OUT_DIR, name)
        open(path, 'w', encoding='utf-8').write(wrap(body))
        svg_png = os.path.join(TMP, name + '.png')
        if os.path.exists(svg_png):
            os.remove(svg_png)
        subprocess.run(['qlmanage', '-t', '-s', '1024', '-o', TMP, path],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        assert os.path.exists(svg_png), f'{name} 渲染失败'
        out = os.path.join(OUT_DIR, name.replace('.svg', '_1024.png'))
        from PIL import Image
        Image.open(svg_png).save(out)
        print('  svg->png', os.path.basename(out))


def gradient_bg():
    from PIL import Image
    top, bot = (0xFA, 0xF6, 0xEC), (0xED, 0xE5, 0xD2)
    img = Image.new('RGB', (1024, 1024))
    px = img.load()
    for y in range(1024):
        t = y / 1023
        c = tuple(round(a + (b - a) * t) for a, b in zip(top, bot))
        for x in range(1024):
            px[x, y] = c
    img.save(os.path.join(OUT_DIR, 'gs_reader_icon_bg_1024.png'))
    print('  bg gradient')


def windows_ico():
    from PIL import Image
    src = Image.open(os.path.join(OUT_DIR, 'gs_reader_icon_1024.png')).convert('RGBA')
    src.save(os.path.join(ROOT, 'windows', 'runner', 'resources', 'app_icon.ico'),
             sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    print('  windows ico (7 sizes)')


def linux_icons():
    """GTK runner 从 linux/icons 取窗口图标（512 入 bundle，其余供 .desktop/打包）"""
    from PIL import Image
    src = Image.open(os.path.join(OUT_DIR, 'gs_reader_icon_1024.png')).convert('RGBA')
    import shutil
    shutil.copy(os.path.join(OUT_DIR, 'gs_reader_icon.svg'),
                os.path.join(LINUX_ICONS, 'gs_reader_icon.svg'))
    for s in (512, 256, 128, 64, 48, 32):
        src.resize((s, s), Image.LANCZOS).save(
            os.path.join(LINUX_ICONS, f'gs_reader_icon_{s}.png'))
    print('  linux/icons synced')


def main():
    print('==> 派生变体 SVG')
    build()
    print('==> 渲染 1024 PNG')
    render()
    gradient_bg()
    windows_ico()
    linux_icons()
    print('完成。下一步：dart run flutter_launcher_icons')


if __name__ == '__main__':
    sys.exit(main())