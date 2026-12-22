use nqp;
use experimental :rakuast;

# =============================================================================
# Reku::Parse —— 字符串/文件 → RakuAST::CompUnit（唯一解析口径）。
#
# 改造自 rakufmt 的 RakuFmt::Source（Artistic-2.0，raku-pm 1.7.0 已引入同款）：
#   - compile-quietly：静默 $*ERR，顶层代码不执行、BEGIN/CHECK 会执行
#     （与 raku -c 同语义）
#   - forget-packages：解析会把 our/unit 声明装进符号表，同进程二次解析
#     同一文件会撞 Redeclaration —— raku-pm 1.8.0 期间实测修的三处：
#     (1) unit class/module 的 scope 是 'unit'，只认 'our' 会漏收；
#     (2) use/预编译装的包不在 GLOBAL::（EVAL 的才在），导航要走 EVAL 项；
#     (3) our sub 装进所在包的 WHO，收集要带包上下文，& 键直删。
#     forget-names 供子进程驱动在编译目标前摘掉自己 use 进来的例程
#     （只摘例程不摘包 —— 包被摘后目标自己的 use 不重载 → typename 失效）。
#
# 保留 origin/字面量标记/注释扫描（Fmt::Source 的全部能力），fmt 与
# types 都要从这里拿 Source。
# =============================================================================
unit module Reku::Parse;

#| 一条注释：`#` 行注释或 `#`(...)` 嵌入注释。
class Reku::Comment {
    has Int:D $.from is required;
    has Int:D $.to   is required;
    #| 行首除空白外无其他内容。
    has Bool:D $.own-line is required;
}

#| 一篇解析后的源码：文本、AST、以及定位辅助（origin/字面量/注释/行列）。
class Reku::Parsed {
    has Str:D $.text is required;
    has Str:D $.name = '<input>';
    has RakuAST::CompUnit $.ast;
    #| 每个带 origin 的节点（父先子后，各一次）。
    has RakuAST::Node:D @.nodes;
    has Reku::Comment:D @.comments;
    has RakuAST::Origin:D @.heredoc-bodies;
    has buf8 $!literal;
    has Int:D @!line-starts;

    submethod TWEAK(--> Nil) {
        $!ast := parse-ast($!text, $!name);
        @!line-starts = 0, |$!text.indices("\n").map(* + 1);
        $!literal = buf8.allocate($!text.chars);
        self!walk($!ast, my %seen);
        self!scan-comments;
    }

    # 独立编译单元（不用 Str.AST —— 那是 EVAL，拒收顶层 use v6.e）。
    sub parse-ast(Str:D $text, Str:D $name --> RakuAST::CompUnit:D) {
        # 自举：目标文本声明的 unit 包可能已在进程里装载（例如用 Reku::Check
        # 自己检查 lib/Reku/Check.rakumod）。编译会撞 Redeclaration /
        # already been exported，且 forget-packages 会把已装载包删掉导致
        # 后续调用缺符号。先暂存并摘除原包，解析完原样恢复（进程状态不变）。
        my $declared := unit-package-name($text);
        my ($saved-parent, $saved-tail, $saved);
        if $declared.chars {
            my ($p, $t) = package-parent($declared);
            if ($p ~~ Stash) && ($p{$t}:exists) {
                $saved-parent = $p;
                $saved-tail = $t;
                $saved = $p{$t};
                $p{$t}:delete;
            }
        }
        # CATCH 在静默的 $*ERR 仍生效时运行，失败信息留到出作用域再报。
        my $ast = try compile-quietly($text);
        my $error = $!;
        forget-packages($_) with $ast;
        if $saved-parent.defined {
            $saved-parent{$saved-tail} := $saved;
        }
        die "无法解析 {$name}:\n" ~ $error.message.indent(4) unless $ast;
        $ast
    }

    #| 文本声明的 unit 包名（module / class / package）；无则空串。
    sub unit-package-name(Str:D $text --> Str) {
        for $text.lines -> $line {
            if $line ~~ / ^^ \s* 'unit' \s+ [ 'module' | 'class' | 'package' ]
                            \s+ ( \w+ [\:\: \w+]* ) / {
                return ~$0;
            }
        }
        ''
    }

    #| 包名 → (父 Stash, 末段键)；父不存在 → (Nil, Nil)。
    sub package-parent(Str:D $name) {
        my @parts = $name.split('::');
        my $tail = @parts.tail;
        my $parent;
        if @parts > 1 {
            my $parent-name = @parts.head(*-1).join('::');
            my $s := try { EVAL "{$parent-name}::" };
            $parent = $s ~~ Stash ?? $s !! Nil;
        }
        else {
            $parent = GLOBAL::;
        }
        ($parent, $tail);
    }

    sub compile-quietly(Str:D $text --> RakuAST::CompUnit:D) {
        my $null = open($*SPEC.devnull, :w);
        LEAVE $null.close;
        my $*ERR = $null;
        temp $PROCESS::ERR = $null;
        nqp::getcomp('Raku').compile(
          $text,
          :target<ast>,
          :compunit_ok(1),
          :grammar(nqp::gethllsym('Raku', 'Grammar')),
          :actions(nqp::gethllsym('Raku', 'Actions')),
        )
    }

    method !walk($node, %seen --> Nil) {
        # RakuAST's visit-children can hand out uninitialized attribute slots
        # (e.g. the type object RakuAST::Regex::Backtrack::Ratchet). With a
        # `RakuAST::Node:D` signature the check throws before the body runs:
        # "must be an object instance ... not a type object".
        # Wide signature + explicit skip (same as Check / Types / Stubs walk).
        return unless $node.defined;
        return if %seen{$node.WHICH}++;
        my $origin = $node.origin;
        @!nodes.push($node) if $origin;

        given $node {
            # 作者当数据敲的文本：这里的 # 不是注释。
            when RakuAST::StrLiteral
              | RakuAST::Regex::Literal
              | RakuAST::Doc::Block
              | RakuAST::Doc::Declarator {
                self!mark($origin, 1) if $origin;
            }
            when .^name.starts-with('RakuAST::Regex::CharClassEnumerationElement') {
                self!mark($origin, 1) if $origin;
            }
            # heredoc 正文在所在行结束后才解析，不在 heredoc 自身 span 里。
            when RakuAST::Heredoc {
                @!heredoc-bodies.push($_) with .body-origin;
            }
        }

        $node.visit-children(-> $child { self!walk($child, %seen) });
    }

    method !mark(RakuAST::Origin:D $origin, Int:D $value --> Nil) {
        $!literal[$_] = $value for $origin.from ..^ $origin.to;
    }

    method !scan-comments(--> Nil) {
        my $text := $!text;
        my int $pos = 0;
        loop {
            my $at = $text.index('#', $pos) // last;
            if $!literal[$at] {
                $pos = $at + 1;
                next;
            }
            my $to = embedded-comment-end($text, $at)
              // ($text.index("\n", $at) // $text.chars);
            my $line-start = @!line-starts[self.line-of($at)];
            @!comments.push: Reku::Comment.new(
              :from($at), :$to,
              :own-line($text.substr($line-start, $at - $line-start).trim eq ''),
            );
            $pos = $to;
        }
    }

    # `#`(...)`、`#`[[...]]` 等：括号可重复，注释终于等数的闭括号。
    sub embedded-comment-end(Str:D $text, Int:D $at --> Int) {
        return Nil unless $text.substr($at + 1, 1) eq '`';
        my constant %pairs = '(' => ')', '[' => ']', '{' => '}', '<' => '>',
          '«' => '»', '「' => '」';
        my $open = $text.substr($at + 2, 1);
        my $close = %pairs{$open} // return Nil;
        my $count = 1;
        $count++ while $text.substr($at + 2 + $count, 1) eq $open;
        my $opener = $open x $count;
        my $closer = $close x $count;
        my int $depth = 1;
        my int $pos = $at + 2 + $count;
        while $pos < $text.chars {
            if $text.substr($pos, $count) eq $opener { ++$depth; $pos += $count }
            elsif $text.substr($pos, $count) eq $closer {
                return $pos + $count unless --$depth;
                $pos += $count;
            }
            else { ++$pos }
        }
        $text.chars
    }

    #| 节点的源码原文。
    method text-of(RakuAST::Node:D $node --> Str:D) {
        my $o = $node.origin;
        $!text.substr($o.from, $o.to - $o.from)
    }

    #| $pos 处的字符是否字面量文本（字符串/正则/Pod/声明文档）。
    method is-literal(Int:D $pos --> Bool:D) {
        $pos < $!text.chars && ?$!literal[$pos]
    }

    #| from..^to 里是否有字面量字符。
    method has-literal(Int:D $from, Int:D $to --> Bool:D) {
        ($from ..^ $to).first({ $!literal[$_] }).defined
    }

    #| from..^to 里是否起点了一个注释。
    method has-comment(Int:D $from, Int:D $to --> Bool:D) {
        so @!comments.first({ $from <= .from < $to })
    }

    #| $pos 起始的行是否必须保留行首空白（heredoc/字符串/注释内）。
    method is-verbatim(Int:D $pos --> Bool:D) {
        so self.is-literal($pos)
          || @!heredoc-bodies.first({ .from <= $pos < .to })
          || @!comments.first({ .from < $pos < .to })
    }

    #| 位置的 0 基行号。
    method line-of(Int:D $pos --> Int:D) {
        my ($lo, $hi) = 0, @!line-starts.end;
        while $lo < $hi {
            my $mid = ($lo + $hi + 1) div 2;
            if @!line-starts[$mid] <= $pos { $lo = $mid } else { $hi = $mid - 1 }
        }
        $lo
    }

    method line-count(--> Int:D) { +@!line-starts }

    method line-start(Int:D $line --> Int:D) { @!line-starts[$line] }

    #| 行尾换行的位置，或文本末尾。
    method line-end(Int:D $line --> Int:D) {
        $line < @!line-starts.end ?? @!line-starts[$line + 1] - 1 !! $!text.chars
    }

    method column-of(Int:D $pos --> Int:D) { $pos - @!line-starts[self.line-of($pos)] }

    #| 给定类型的全部节点。
    method nodes-of(*@types --> Seq:D) {
        @!nodes.grep(-> $n { @types.first({ $n ~~ $_ }, :k).defined })
    }
}

# ---------------------------------------------------------------------------
# forget-packages / forget-names（raku-pm 1.8.0 实测修复的三处全带）
# ---------------------------------------------------------------------------
sub forget-packages(RakuAST::CompUnit:D $ast --> Nil) {
    my @names;
    my @extra-declared;   # 常量等无 sigil 成员：只用于 foreign 判定，不单独删
    # $ctx = 当前包全名（'' = 顶层）。例程必须带包上下文收集。
    # Same as !walk: visit-children can yield type-object slots (uninitialized
    # attributes); a `:D` signature would throw before the body. Wide + skip.
    sub collect($node, Str:D $ctx = '' --> Nil) {
        return unless $node.defined;
        my $new-ctx = $ctx;
        # our / unit 都要收（unit 的 scope='unit'，只认 our 会漏）。
        # 续行：Raku 只认行尾运算符，&& 挂行首会 Missing block。
        if ($node ~~ RakuAST::Package | RakuAST::Class | RakuAST::Module) &&
            $node.name.defined && $node.scope eq any <our unit> {
            @names.push: ($ctx.chars ?? ($ctx ~ '::') !! '') ~ $node.name.canonicalize;
            $new-ctx = $node.name.canonicalize;
        }
        elsif ($node ~~ RakuAST::Sub | RakuAST::Method | RakuAST::Submethod) &&
            $node.can('scope') && ($node.scope // '') eq 'our' &&
            $node.name.defined {
            @names.push: ($ctx.chars ?? ($ctx ~ '::') !! '') ~ '&'
                      ~ $node.name.canonicalize;
        }
        # our constant 在包 WHO 里是无 sigil 键：记入 declared 供 foreign 判定
        elsif $node ~~ RakuAST::VarDeclaration::Constant &&
            $node.can('scope') &&
            (($node.scope // '') eq 'our' || ($node.scope // '') eq 'unit') &&
            $node.name.defined {
            @extra-declared.push: ($ctx.chars ?? ($ctx ~ '::') !! '') ~ $node.name;
        }
        $node.visit-children(-> $c { collect($c, $new-ctx) });
    }
    collect($ast);
    forget-names-core(@names, :extra-declared(@extra-declared));
}

#| 按名摘除（例程 / 包）。驱动在编译目标前摘自己 use 进来的例程。
our sub forget-names(List:D $names --> Nil) { forget-names-core($names) }

sub forget-names-core(List:D $names, List :$extra-declared = () --> List) {
    my $declared = Set.new(|$names.List, |$extra-declared.List);
    # use/预编译装的包不在 GLOBAL::（EVAL 的才在）；多段名走 EVAL 项拿
    # Stash（::() 动态查找不行），按进程缓存。
    state %stash-for;
    for $names.unique.sort(*.split('::').elems) -> $name {
        my @parts = $name.split('::');
        my $parent;
        if @parts > 1 {
            my $parent-name = @parts.head(*-1).join('::');
            $parent = %stash-for{$parent-name} //= do {
                my $s = try { EVAL "{$parent-name}::" };
                $s ~~ Stash ?? $s !! Nil;
            };
        }
        else {
            $parent = GLOBAL::;
        }
        next unless $parent ~~ Stash && ($parent{@parts.tail}:exists);
        # & 键直删（条目本身就是本文件声明的）。
        if @parts.tail.starts-with('&') {
            $parent{@parts.tail}:delete;
            next;
        }
        my $inner = $parent{@parts.tail}.WHO;
        my $foreign = $inner.keys.first({
            $_ ne 'EXPORT' && !.starts-with(any <& $ @ %>) && ($name ~ '::' ~ $_) !(elem) $declared
        });
        # 【第 4 修（Reku 实测）】unit module + `our sub … is export` 的文件
        # 二次解析会撞 "A symbol '&x' has already been exported"。残留点 =
        # EXPORT::ALL::<&sym>（运行时经普通取值链够不着，EVAL 符号查找才
        # 能拿到 Stash；对齐本函数既有 %stash-for 的 EVAL 模式）。
        my $export-all;
        try { $export-all = EVAL "{$name}::EXPORT::ALL::"; CATCH { default { Nil } } };
        if $export-all.defined && $export-all ~~ Stash {
            for $export-all.keys -> $k {
                $export-all{$k}:delete if $k.starts-with('&');
            }
        }
        $parent{@parts.tail}:delete unless $foreign.defined;
    }
    Nil
}

#| 便捷入口：文本 → Reku::Parsed（解析失败 die）。
our sub parse(
    Str:D $text,
    Str:D :$name = '<input>',
    --> Reku::Parsed:D
) is export {
    Reku::Parsed.new(:$text, :$name)
}
