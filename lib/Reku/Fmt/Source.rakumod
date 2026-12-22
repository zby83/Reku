# 改造自 rakufmt（ugexe/Raku-rakufmt, Artistic-2.0）的 RakuFmt::Source：
# 保留其 origin/字面量标记/注释扫描/forget-packages 设计，仅改命名空间、
# 去掉 use v6.e.PREVIEW（本项目 raku: 6.d 实测可跑）。勿与上游漂移过远，
# 合并上游改动前先跑 t/fmt-fidelity.t。
use nqp;
use experimental :rakuast;
use Reku::Parse;

#| A comment found in the source: plain `#` to the end of the line, or an
#| embedded `#`(...)` comment.
class Reku::Fmt::Comment {
    has Int:D $.from is required;
    has Int:D $.to   is required;
    #| True if nothing but whitespace precedes the comment on its line.
    has Bool:D $.own-line is required;
}

#| A source file parsed into a RakuAST tree, with the lookups rules need to
#| relate nodes back to the text they came from. Rules receive one in
#| `edits`, and the formatter parses a new one after each rule that changes
#| the text.
class Reku::Fmt::Source {
    has Str:D $.text is required;
    has Str:D $.name = '<input>';
    has RakuAST::CompUnit $.ast;
    #| Every node with an origin, parents before children, each node once.
    has RakuAST::Node:D @.nodes;
    has Reku::Fmt::Comment:D @.comments;
    #| The origins of heredoc bodies.
    has RakuAST::Origin:D @.heredoc-bodies;
    #| One byte per character of the text, set where the character is literal
    #| text. A `#` there does not start a comment.
    has buf8 $!literal;
    has Int:D @!line-starts;

    submethod TWEAK(--> Nil) {
        $!ast := parse-ast($!text, $!name);
        @!line-starts = 0, |$!text.indices("\n").map(* + 1);
        $!literal = buf8.allocate($!text.chars);
        self!walk($!ast, my %seen);
        self!scan-comments;
    }

    # A standalone compilation unit rather than Str.AST, which is an EVAL
    # and so refuses a `use v6.e` at the top of the file.
    sub parse-ast(Str:D $text, Str:D $name --> RakuAST::CompUnit:D) {
        # A CATCH block would run while the silenced $*ERR is still in
        # effect, so report the failure after leaving its scope.
        my $ast := try compile-quietly($text);
        my $error = $!;

        # 【Reku 第 5 修】unit module + `our sub … is export` 文件的第二次
        # 解析会撞 "A symbol '&x' has already been exported"：目标 use 链
        # 真实加载（raku -c 语义）+ 目标自身导出已登记进进程导出表，包
        # stash 摘除够不着它。fix：把错误里的冲突符号名 forget 后重试一次。
        # 【第 7 修】同族另一形态（fire-fly Linux 实测）：
        # "Merging GLOBAL symbols failed: duplicate definition of symbol
        # Broker"——use 链已加载同名包，二次 parse 时 GLOBAL 合并冲突；
        # 包名同样走 forget+retry。两种形态统一识别。
        my $is-dup := $error.defined
            && ($error.message.contains('already been exported')
                || $error.message.contains('duplicate definition of symbol'));
        unless $is-dup {
            forget-packages($ast) with $ast;
            die "Could not parse $name:\n" ~ $error.message.indent(4)
              unless $ast;
            return $ast;
        }
        # 冲突时：摘本文件声明的完整名单（& 例程 + 包名——包分支里会清
        # EXPORT::ALL::&sym，那才是真正的残留点）→ 重试一次
        my $ast2;
        {
            my @names = $error.message.lines
                .grep({ .contains('already been exported') })
                .map({ my $m = .match(/'&' ( \w+ )/); $m ?? "&" ~ $m[0] !! Nil })
                .grep(*.defined);
            # duplicate definition of symbol X：X 是包名（无 & 前缀）
            for $error.message.lines.grep({ .contains('duplicate definition of symbol') }) -> $dl {
                my $m := $dl.match(/'symbol' \s+ ( [\w+]+ )/);
                @names.push: ~$0 if $m.defined;
            }
            # 包名：从原文推断 unit module 声明（包分支里会清 EXPORT::ALL::&sym）
            if $text ~~ / 'unit' \s+ 'module' \s+ ( \w+ [\:\: \w+]* ) / {
                @names.push: ~$0;
            }
            Reku::Parse::forget-names(@names.List);
            $ast2 := try compile-quietly($text);
        }
        my $error2 = $!;
        forget-packages($_) with $ast2;
        die "Could not parse $name:\n"
          ~ ($error2.defined ?? $error2.message !! $error.message).indent(4)
          unless $ast2;
        $ast2
    }

    # Parsing runs BEGIN time code for real. A package the file declares
    # under one that a `use` loaded, e.g. `package Zef::CLI` after `use Zef`,
    # stays installed in that loaded package, and parsing the file again
    # would find its declarations and exports already there. A package that
    # holds nothing but what the file declared is removed. A package that
    # also holds packages from elsewhere, e.g. a stub another module made,
    # only loses its exports.
    sub forget-packages(RakuAST::CompUnit:D $ast --> Nil) {
        my @names;
        my @extra-declared;   # 常量等无 sigil 成员：只用于 foreign 判定，不单独删
        # $ctx = 当前包全名（'' = 顶层）。例程必须带包上下文收集：
        # `our sub` 装进所在包的 WHO（如 Reku::Client::&normalize-path），
        # 只推裸名会去 GLOBAL 找（找不到 = 静默不删 = 重解析撞车）。
        # Same as Reku::Parse: visit-children can yield a type-object slot
        # for an uninitialized attribute; `:D` would throw before the body.
        sub collect($node, Str:D $ctx = '' --> Nil) {
            return unless $node.defined;
            my $new-ctx = $ctx;
            # our / unit 都要收：`unit class X` 实测 scope='unit'，只认 'our'
            # 会让 unit 类的二次解析撞 Redeclaration（fmt 每条规则后重解析）。
            # 注意续行：Raku 只认行尾运算符，&& 挂行首会「Missing block」。
            if ($node ~~ RakuAST::Package | RakuAST::Class | RakuAST::Module) &&
                $node.name.defined && $node.scope eq any <our unit> {
                @names.push: ($ctx.chars ?? ($ctx ~ '::') !! '') ~ $node.name.canonicalize;
                $new-ctx = $node.name.canonicalize;
            }
            # our 例程：& 前缀标明是子例程键（stash 里带 sigil）。
            # 顶层 our 例程（ctx=''）装进 GLOBAL 也覆盖。
            # RakuAST::Macro 本运行时不存在（实测），别加回去。
            elsif ($node ~~ RakuAST::Sub | RakuAST::Method | RakuAST::Submethod) &&
                $node.can('scope') && ($node.scope // '') eq 'our' &&
                $node.name.defined {
                @names.push: ($ctx.chars ?? ($ctx ~ '::') !! '') ~ '&'
                          ~ $node.name.canonicalize;
            }
            # our constant 在包 WHO 里是无 sigil 键：记入 declared 供 foreign
            # 判定（否则 foreign 检查把本文件常量当外来内容 → 包不删 → 二次
            # 解析 duplicate symbol，Rakuish Data::Duck 实测）。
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

    #| 按名从符号表摘除。子进程驱动在编译目标文件前，用它摘掉自己 `use`
    #| 进来的【例程】（如 Reku::Fmt::Rules::&builtin-rules），否则目标恰好
    #| 是这些文件时二次声明撞 Redeclaration。注意驱动【不能删包/类】：目标
    #| 自己 `use` 的模块被删后 use 不会重载（已加载标记还在）→ typename 失效。
    method forget-names(List:D $names --> Nil) { forget-names-core($names) }

    sub forget-names-core(List:D $names, List :$extra-declared = () --> List) {
        my $declared := Set.new(|$names.List, |$extra-declared.List);
        # 【实测坑】`use`/预编译装进来的包【不在 GLOBAL::】（EVAL 的才在），
        # 原版 GLOBAL:: 导航对它们 :exists=False 静默跳过 = 从不删除。多段名
        # 走 EVAL 项拿 Stash（::() 动态查找不行、EVAL 项可以），按进程缓存
        # （Stash 不搬家，每名字只 EVAL 一次）。
        state %stash-for;   # 'Reku::Client' => Stash
        for $names.unique.sort(*.split('::').elems) -> $name {
            my @parts = $name.split('::');
            my $parent;
            if @parts > 1 {
                my $parent-name := @parts.head(*-1).join('::');
                $parent = %stash-for{$parent-name} //= do {
                    my $s := try { EVAL "{$parent-name}::" };
                    $s ~~ Stash ?? $s !! Nil;
                };
            }
            else {
                $parent = GLOBAL::;          # 裸名（顶层 our 例程）在 GLOBAL
            }
            next unless $parent ~~ Stash && ($parent{@parts.tail}:exists);
            # 子例程键（&name）直接删：条目本身就是本文件声明的，不存在
            # 「外来内容」问题；foreign 检查只对包/类有意义。
            if @parts.tail.starts-with('&') {
                $parent{@parts.tail}:delete;
                next;
            }
            my $inner = $parent{@parts.tail}.WHO;
            my $foreign = $inner.keys.first({
                $_ ne 'EXPORT' && !.starts-with(any <& $ @ %>) && ($name ~ '::' ~ $_) !(elem) $declared
            });
            if $foreign.defined {
                $inner<EXPORT>:delete;
            }
            else {
                $parent{@parts.tail}:delete;
            }
        }
        Nil
    }

    sub compile-quietly(Str:D $text --> RakuAST::CompUnit:D) {
        # Compile-time worries (e.g. "useless use") are the compiler's
        # business, not the formatter's.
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
        # Same as Reku::Parse: skip undefined children (type-object slots).
        return unless $node.defined;
        return if %seen{$node.WHICH}++;
        my $origin = $node.origin;
        @!nodes.push($node) if $origin;

        given $node {
            # Text the author typed as data. A `#` in here never starts a
            # comment.
            when RakuAST::StrLiteral
              | RakuAST::Regex::Literal
              | RakuAST::Doc::Block
              | RakuAST::Doc::Declarator {
                self!mark($origin, 1) if $origin;
            }
            when .^name.starts-with('RakuAST::Regex::CharClassEnumerationElement') {
                self!mark($origin, 1) if $origin;
            }
            # The body of a heredoc is parsed after its line ends, so it is
            # not inside the heredoc's own span.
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
            my $at := $text.index('#', $pos) // last;
            if $!literal[$at] {
                $pos = $at + 1;
                next;
            }
            my $to := embedded-comment-end($text, $at)
              // ($text.index("\n", $at) // $text.chars);
            my $line-start = @!line-starts[self.line-of($at)];
            @!comments.push: Reku::Fmt::Comment.new(
              :from($at), :$to,
              :own-line($text.substr($line-start, $at - $line-start).trim eq ''),
            );
            $pos = $to;
        }
    }

    # `#`(...)`, `#`[[...]]` and friends: the opener may be repeated, and
    # the comment ends at the same number of closers.
    sub embedded-comment-end(Str:D $text, Int:D $at --> Int) {
        return Nil unless $text.substr($at + 1, 1) eq '`';
        my constant %pairs = '(' => ')', '[' => ']', '{' => '}', '<' => '>',
          '«' => '»', '「' => '」';
        my $open := $text.substr($at + 2, 1);
        my $close := %pairs{$open} // return Nil;
        my $count = 1;
        $count++ while $text.substr($at + 2 + $count, 1) eq $open;
        my $opener := $open x $count;
        my $closer := $close x $count;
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

    #| The source text of a node.
    method text-of(RakuAST::Node:D $node --> Str:D) {
        my $o = $node.origin;
        $!text.substr($o.from, $o.to - $o.from)
    }

    #| True if the character at $pos is literal text: string contents,
    #| regex literals, Pod, declarator docs.
    method is-literal(Int:D $pos --> Bool:D) {
        $pos < $!text.chars && ?$!literal[$pos]
    }

    #| True if any character in from..^to is literal text.
    method has-literal(Int:D $from, Int:D $to --> Bool:D) {
        ($from ..^ $to).first({ $!literal[$_] }).defined
    }

    #| True if a comment starts in from..^to.
    method has-comment(Int:D $from, Int:D $to --> Bool:D) {
        so @!comments.first({ $from <= .from < $to })
    }

    #| True if a line starting at $pos must keep its leading whitespace:
    #| it is inside a heredoc body, a string or a comment.
    method is-verbatim(Int:D $pos --> Bool:D) {
        so self.is-literal($pos)
          || @!heredoc-bodies.first({ .from <= $pos < .to })
          || @!comments.first({ .from < $pos < .to })
    }

    #| Zero based line number of a position.
    method line-of(Int:D $pos --> Int:D) {
        my ($lo, $hi) = 0, @!line-starts.end;
        while $lo < $hi {
            my $mid := ($lo + $hi + 1) div 2;
            if @!line-starts[$mid] <= $pos { $lo = $mid } else { $hi = $mid - 1 }
        }
        $lo
    }

    method line-count(--> Int:D) { +@!line-starts }

    method line-start(Int:D $line --> Int:D) { @!line-starts[$line] }

    #| Position of the newline ending a line, or the end of the text.
    method line-end(Int:D $line --> Int:D) {
        $line < @!line-starts.end ?? @!line-starts[$line + 1] - 1 !! $!text.chars
    }

    method column-of(Int:D $pos --> Int:D) { $pos - @!line-starts[self.line-of($pos)] }

    #| Nodes of any of the given types.
    method nodes-of(*@types --> Seq:D) {
        @!nodes.grep(-> $n { @types.first({ $n ~~ $_ }, :k).defined })
    }
}
