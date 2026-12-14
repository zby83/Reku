unit class Reku::SourceFiles;

# =============================================================================
# 源文件发现（Reku 的统一口径，fmt / lint / types 共用）：
#   - lib/ bin/ t/ tools/ xt/ 递归（目录名单）
#   - 根目录散落的源码文件
# 模块扩展名单独列（Raku 无统一 provides 出口可引用，这里即唯一出处；
# 若未来做成发行版工具再考虑从 META6 provides 推导）。
# 测试/脚本扩展名（.raku .rakutest .t）是另一回事，单独列。
#
# 以 class + method 形式暴露（与 RakuPM 同一惯例：our sub 不进包 stash）。
# =============================================================================

my @MODULE-EXTS = <.rakumod .rakumo .pm6 .pl6>;
my @SOURCE-EXTS = (|@MODULE-EXTS, |<.raku .rakutest .t>);

method module-extensions(--> List) { @MODULE-EXTS.List }

method source-file(IO::Path:D $e --> Bool) {
    so @SOURCE-EXTS.first({ $e.basename.ends-with($_) })
}

method discover(IO::Path:D $dir --> List) {
    my @out;
    my sub walk(IO::Path:D $d) {
        for $d.dir -> $e {
            next if $e.basename.starts-with('.');    # .git / .precomp / 隐藏项
            if $e.d { walk($e) }
            elsif $e.f && self.source-file($e) { @out.push: $e }
        }
    }
    for <lib bin t tools xt> -> $name {
        my $d = $dir.add($name);
        walk($d) if $d.d;
    }
    for $dir.dir -> $e {                            # 根目录散落的源码
        next unless $e.f && !$e.basename.starts-with('.');
        @out.push: $e if self.source-file($e);
    }
    @out.sort(*.absolute.Str).List
}
