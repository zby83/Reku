#!/usr/bin/env raku
# =============================================================================
# tools/install-hooks.raku — 安装 Reku 预提交钩子（版本一致性 + lint --staged
# + fmt --staged --check 门禁）。
#
# 一次性本地操作，不改被跟踪文件（.git/ 不入库）。在仓库根目录运行：
#     raku tools/install-hooks.raku            # 安装 pre-commit 钩子
#     raku tools/install-hooks.raku --remove   # 卸载
# 钩子三步：版本三处一致性 → lint --staged（parse-error 硬错误阻断）→
# fmt --staged --check（暂存文件未格式化阻断）。
# 临时跳过：git commit --no-verify；临时关闭：REKU_HOOK=0 git commit ...
# =============================================================================

my IO::Path $root  = $*PROGRAM.parent.parent.absolute.IO;
my IO::Path $hooks = $root.add('.git/hooks');
my IO::Path $target = $hooks.add('pre-commit');

die "找不到 {$hooks} —— 这不是一个 git 工作树？" unless $hooks.d;

my Bool $remove = False;
for @*ARGS -> $a {
    if $a eq '--remove' { $remove = True }
    else { die "未知参数：{$a}（只支持 --remove）" }
}

if $remove {
    if $target.e {
        $target.unlink;
        say "已移除钩子：.git/hooks/pre-commit";
    } else {
        say "没有已安装的 pre-commit 钩子";
    }
    exit 0;
}

sub posix(Str:D $p --> Str:D) { $p.subst('\\', '/', :g) }

my $raku = posix($*EXECUTABLE.Str);
my $lib  = posix($root.add('lib').Str);
my $cli  = posix($root.add('bin/reku.raku').Str);

# 钩子正文用 raw heredoc（q:to），占位符替换——避免 sh 的 $ 被 Raku 插值。
my $hook = q:to/HOOK/;
#!/bin/sh
# Reku 预提交门禁（本地状态，不入库；由 raku tools/install-hooks.raku 生成）。
# 1) 版本一致性：META6.json ↔ README 版本行 ↔ Changes 最新条目（三处同步）。
# 2) lint --staged：只查 git 暂存区源文件，parse-error 硬错误阻断。
# 3) fmt --staged --check：暂存源文件必须是格式化状态。
# 临时跳过：git commit --no-verify；临时关闭：REKU_HOOK=0 git commit ...
if [ "$REKU_HOOK" = "0" ]; then exit 0; fi

# --- 版本三处同步（秒级）---
V_META=$("@@RAKU@@" -e 'use JSON::Fast; say from-json("META6.json".IO.slurp)<version>')
V_README=$(grep -o '当前版本：[0-9][0-9.]*' README.md | head -1 | sed 's/当前版本：//')
V_CHANGES=$(grep -m1 '^## ' Changes | sed 's/^## //; s/ - .*//')
if [ "$V_META" != "$V_README" ] || [ "$V_META" != "$V_CHANGES" ]; then
  echo "pre-commit: 版本三处不同步——META6=$V_META README=$V_README Changes=$V_CHANGES" >&2
  echo "  修齐后重试，或 git commit --no-verify 跳过本次。" >&2
  exit 1
fi

# --- lint --staged（parse-error 硬错误阻断）---
"@@RAKU@@" "-I@@LIB@@" "@@CLI@@" lint --staged --quiet || exit 1

# --- fmt --staged --check（暂存文件未格式化阻断；--lenient=已知 unit
#     module 二次 parse 局限不阻断，语法硬错误由上面 lint 把关）---
"@@RAKU@@" "-I@@LIB@@" "@@CLI@@" fmt --staged --check --quiet --lenient || exit 1

exit 0
HOOK

$hook = $hook.subst('@@RAKU@@', $raku, :g).subst('@@LIB@@', $lib, :g).subst('@@CLI@@', $cli, :g);

if $target.e {
    my IO::Path $bak = $hooks.add('pre-commit.bak');
    $target.copy($bak);
    say "已备份原有钩子：{$bak.basename}";
}
$target.spurt($hook, :enc('utf8'));
try $target.chmod(0o755);

say "已安装钩子：.git/hooks/pre-commit";
say "  → 三步门禁：版本三处一致 → lint --staged（parse-error 阻断）→ fmt --staged --check --lenient";
say "    临时跳过 git commit --no-verify；临时关闭 REKU_HOOK=0";
