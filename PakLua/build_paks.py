# -*- coding: utf-8 -*-
"""PakLua/build_paks.py — 把本目录每个 <pak名>/ 文件夹编译打包成 bank/ 里对应的 .pak

用法:
    python build_paks.py                 # 构建全部 (输出覆盖 bank/ 对应 pak, 并尝试装进游戏 mods/)
    python build_paks.py --out DIR       # 只输出到指定目录, 不动 bank/ 不装游戏
    python build_paks.py --only 撒花mod_999_P
    python build_paks.py --list          # 只打印映射表

每个文件夹里的 pak.json 描述打包方式:
    pak        输出的 .pak 文件名 (= bank/ 里的名字, 也是游戏 mods/ 里的名字)
    mod_id     bank/mods.json 清单里对应的 mod id
    main       主 Lua: {file: 文件名(相对本文件夹, ../ = 共享启动器), inner: pak内路径}
    extra      追加条目 [{file, inner}, ...]
    init_extra true = 追加共享启动器 NRCLuaStateInit.luac (所有 pak 内嵌同一份)

!! 编译依赖私有工具链 (游戏 Lua 字节码容器 MLE 的加密器, 含密钥, 不随本仓库分发):
    会按顺序在以下位置找 nrc_lua.py (需提供 compile_to_mle):
      1. 环境变量 PAKLUA_TOOLCHAIN 指向的目录
      2. 本目录旁的 _private/            (推荐: 把 nrc_lua.py 拷进来, 已被 .gitignore 忽略)
      3. 仓库旁的 ../zoom/               (开发机捷径)
    密钥与工具链说明见桌面《解密Key.md》(只留在本地, 不要上传)。
"""
import os, sys, json, glob, struct, hashlib, shutil

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
GAME_MODS = None
for pat in (r'F:\WeGameApps\rail_apps\洛克王国：世界(2002304)\Win64\NRC\Content\Paks\mods',):
    if os.path.isdir(os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(
            os.path.dirname(pat)))))):
        GAME_MODS = pat
MAGIC = 0x5A6F12E1
INIT_LUA = os.path.join(HERE, 'NRCLuaStateInit.lua')
INIT_INNER = 'NRC/Content/ScriptC/NRCLuaStateInit.luac'

def load_toolchain():
    cands = []
    if os.environ.get('PAKLUA_TOOLCHAIN'):
        cands.append(os.environ['PAKLUA_TOOLCHAIN'])
    cands.append(os.path.join(HERE, '_private'))
    cands.append(os.path.normpath(os.path.join(REPO, '..', 'zoom')))
    for d in cands:
        if os.path.isfile(os.path.join(d, 'nrc_lua.py')):
            sys.path.insert(0, d)
            try:
                from nrc_lua import compile_to_mle
                return compile_to_mle
            except Exception as e:
                print('!! 找到 %s 但导入失败: %s' % (d, e))
    sys.exit('!! 找不到编译工具链 nrc_lua.py (含密钥, 不随仓库分发).\n'
             '   把它放到 %s 或设置环境变量 PAKLUA_TOOLCHAIN 指向它所在目录.\n'
             '   详见桌面《解密Key.md》.' % os.path.join(HERE, '_private'))

def validate(mle, tag):
    from nrc_lua import mle_decrypt_file, r_nrc_func, BR
    f = r_nrc_func(BR(mle_decrypt_file(mle)[1:]))
    def count(a):
        return 1 + sum(count(p) for p in a['protos'])
    print('  %-24s protos=%d maxstack=%s bytes=%s' % (tag, count(f), f['maxstack'], format(len(mle), ',')))

def write_pak(files, out):
    """files = [(inner_path, bytes), ...] -> UE pak (与游戏加载格式一致)"""
    body = bytearray()
    index_entries = []
    for name, data in files:
        off = len(body)
        body += struct.pack('<QQQI', 0, len(data), len(data), 0)
        body += hashlib.sha1(data).digest()
        body += struct.pack('<IB', 0, 0)
        body += data
        index_entries.append((name, off, len(data)))
    idx = bytearray()
    mount = b'../../../\x00'
    idx += struct.pack('<I', len(mount)) + mount + struct.pack('<I', len(files))
    dat = dict(files)
    for name, off, sz in index_entries:
        nb = name.encode('utf-8') + b'\x00'
        idx += struct.pack('<I', len(nb)) + nb
        idx += struct.pack('<QQQI', off, sz, sz, 0)
        idx += hashlib.sha1(dat[name]).digest()
        idx += struct.pack('<IB', 0, 0)
    idx = bytes(idx)
    out_bytes = bytes(body) + idx + b'\x00' * 17
    out_bytes += struct.pack('<IIqq', MAGIC, 8, len(body), len(idx)) + hashlib.sha1(idx).digest() + b'\x00' * 160
    open(out, 'wb').write(out_bytes)
    return len(out_bytes)

def read(p, inner):
    lua = open(p, encoding='utf-8').read()
    return compile_to_mle(lua, chunkname=inner.replace('/', chr(92)), strip=False)

def main():
    argv = sys.argv[1:]
    outdir = None
    only = None
    listing = False
    install = True
    if '--out' in argv:
        outdir = argv[argv.index('--out') + 1]
        argv.remove('--out'); argv.remove(outdir)
        install = False
    if '--only' in argv:
        only = argv[argv.index('--only') + 1]
        argv.remove('--only'); argv.remove(only)
    if '--list' in argv:
        listing = True
        argv.remove('--list')
    global compile_to_mle, INIT_MLE
    if not listing:
        compile_to_mle = load_toolchain()
        INIT_MLE = read(INIT_LUA, INIT_INNER)   # 共享启动器只编译一次, 各pak字节一致
    folders = sorted(d for d in os.listdir(HERE)
                     if os.path.isdir(os.path.join(HERE, d)) and not d.startswith('_'))
    print('found %d pak folders' % len(folders))
    ok = 0
    for d in folders:
        dj = os.path.join(HERE, d, 'pak.json')
        if not os.path.isfile(dj):
            print('!! %s: 缺 pak.json, 跳过' % d)
            continue
        man = json.load(open(dj, encoding='utf-8'))
        if listing:
            print('  %-22s -> %-22s  main=%s' % (d, man['pak'], man['main']['file']))
            continue
        if only and d != only:
            continue
        print('== %s' % d)
        files = []
        main_inner = man['main']['inner']
        mf = os.path.normpath(os.path.join(HERE, d, man['main']['file']))
        if os.path.samefile(mf, INIT_LUA):
            files.append((main_inner, INIT_MLE))
            validate(files[0][1], 'NRCLuaStateInit.lua (共享)')
        else:
            files.append((main_inner, read(mf, main_inner)))
            validate(files[0][1], man['main']['file'])
        for e in man.get('extra') or []:
            ef = os.path.normpath(os.path.join(HERE, d, e['file']))
            files.append((e['inner'], read(ef, e['inner'])))
            validate(files[-1][1], e['file'])
        if man.get('init_extra'):
            files.append((INIT_INNER, INIT_MLE))   # 所有pak内嵌同一份启动器字节
        out = os.path.join(outdir or os.path.join(REPO, 'bank'), man['pak'])
        os.makedirs(os.path.dirname(out) or '.', exist_ok=True)
        n = write_pak(files, out)
        print('  wrote %s %sB' % (out, format(n, ',')))
        if install and GAME_MODS:
            try:
                os.makedirs(GAME_MODS, exist_ok=True)
                shutil.copy(out, os.path.join(GAME_MODS, man['pak']))
            except PermissionError:
                print('  !! 游戏开着锁文件, 关游戏后重跑即可安装到游戏')
        ok += 1
    print('done: %d pak built' % ok)

if __name__ == '__main__':
    main()
