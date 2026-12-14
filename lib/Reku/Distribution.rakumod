# =============================================================================
# Reku::Distribution —— provides 扫描/路径映射（Lint 的 unused-use 用）。
#
# 从 raku-pm Distribution 精选三件（模块源扩展名清单 / provides-with-paths /
# scan-provides），行为与 raku-pm 0.87.1 同源。lint 的 unused-use 规则用它
# 把「lib/ 下模块名 → 路径」映射出来（子串匹配判 use 是否真用了）。
# =============================================================================

unit class Reku::Distribution;

# 模块源文件的扩展名 —— 全项目唯一口径（顺序即探测优先级）。
# .rakumod 现代；.pm6/.pm 早期写法（Rakudo 自己就把 .pm 当 Raku 模块加载）。
# .rakudoc 不在列表——它是文档，声明进 provides 会让 Rakudo 去「加载」一个
# 文档文件而失败。
my @MODULE-EXTS = '.rakumod', '.pm6', '.pm';

#| 模块源扩展名的只读视图。
method module-extensions(--> List) { @MODULE-EXTS.List }

#| 模块名 -> 发行版根相对路径（Foo::Bar → lib/Foo/Bar.rakumod）。
#| 按 @MODULE-EXTS 逐个探测；找不到的模块直接跳过。
method provides-with-paths(IO::Path $root, @modules --> Hash) {
    my $lib = $root.add('lib');
    my %h;
    for @modules.unique -> $mod {
        my @parts = $mod.split('::');
        for @MODULE-EXTS -> $ext {
            my @seg = 'lib', |@parts[0..*-2], @parts[*-1] ~ $ext;
            my $rel := @seg.join('/');   # 统一正斜杠：Windows 的 \ 会让下游拼错
            if $lib.add(@seg[1..*].join('/')).e {
                %h{$mod} = $rel;
                last;
            }
        }
    }
    %h
}

#| 反方向：扫 root/lib 下的模块源文件反推模块名列表（provides 候选全集）。
#| 跳过任何以 `.` 开头的路径段（.precomp 等）。
method scan-provides(IO::Path $root --> List) {
    my $lib = $root.add('lib');
    return () unless $lib.d;
    my %seen;
    for self!walk-source-files($lib) -> $f {
        my @seg = $f.relative($lib).Str.subst('\\', '/', :g).split('/').grep(*.chars);
        next unless @seg.elems;
        my $leaf = @seg.pop;
        $leaf = $leaf.subst(/'.' \w+ $/, '');    # 去掉扩展名（/'.'/ 是字面点号）
        next unless $leaf.chars;
        @seg.push($leaf);
        %seen{@seg.join('::')} = True;
    }
    %seen.keys.sort.List
}

# lib/ 下递归走模块源文件（跳过点段）。
method !walk-source-files(IO::Path $dir --> List) {
    my @out;
    my sub visit(IO::Path $d) {
        for $d.dir -> $child {
            next if $child.basename.starts-with('.');
            if $child.d { visit($child) }
            elsif @MODULE-EXTS.first({ $child.basename.ends-with($_) }) {
                @out.push: $child;
            }
        }
    }
    visit($dir);
    @out.List
}
