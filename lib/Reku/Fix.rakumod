use Reku::Edit;
use Reku::Parse;
use Reku::Lint;
use experimental :rakuast;

# =============================================================================
# Reku::Fix —— 修复引擎：规则注册表 + 诊断→TextEdit 规划 + 应用/闭环验证。
#
# 规则来自现有 Reku::Lint 诊断（宁漏勿误）：
#   bind-then-write (safe)    my $x := <值> 后被改写 → := 改回 =
#   unused-use      (条件)    删除未使用的本地 use 语句：目标模块仅纯声明时 safe；
#                             含 BEGIN/其他 use/顶层可执行代码等加载期副作用时 review
#   prefer-bind     (review)  my $x = <值> 从未改写 → = 改为 :=（需确认无 rw 依赖）
#   perl-to-raku    (safe)    .perl 方法调用 → .raku
#   perl-var-to-raku (safe)   $*PERL → $*RAKU
# missing-type 等没有确定性改写，不进入自动修复注册表（保持诊断可见）。
#
# 安全分级：
#   safe   —— 默认 --write 即可落盘；
#   review —— 只有显式 --unsafe 才落盘；否则仅作为建议/JSON 的 suggested 输出。
# =============================================================================
unit module Reku::Fix;

my %FIX-RULES = (
    'bind-then-write' => %(
        id          => 'bind-then-write',
        diagnostic  => 'bind-then-write',
        safety      => 'safe',
        description => '值绑定后被改写：`my $x := …` 改回 `my $x = …`（恢复可写容器）',
    ),
    'unused-use' => %(
        id          => 'unused-use',
        diagnostic  => 'unused-use',
        safety      => 'review',
        description => '删除未使用的本地模块 use 语句（目标模块仅纯声明时自动升为 safe；否则 review 需 --unsafe）',
    ),
    'prefer-bind' => %(
        id          => 'prefer-bind',
        diagnostic  => 'prefer-bind',
        safety      => 'review',
        description => '未重绑定的 my 变量 `=` 改 `:=`（review：确认无 rw 依赖，需 --unsafe）',
    ),
    'perl-to-raku' => %(
        id          => 'perl-to-raku',
        diagnostic  => 'perl-to-raku',
        safety      => 'safe',
        description => '.perl 方法调用 → .raku（Rakudo 2026.02 起弃用）',
    ),
    'perl-var-to-raku' => %(
        id          => 'perl-var-to-raku',
        diagnostic  => 'perl-var-to-raku',
        safety      => 'safe',
        description => '$*PERL → $*RAKU（6.e 起弃用 $*PERL）',
    ),
);

my @RULE-ORDER = <bind-then-write unused-use prefer-bind perl-to-raku perl-var-to-raku>;

#| 自动修复规则表（id / diagnostic / safety / description）。
our sub fix-rules(--> List:D) is export {
    my @out;
    for @RULE-ORDER -> $id {
        my %r = %FIX-RULES{$id};
        @out.push: %(
            id          => %r<id>,
            diagnostic  => %r<diagnostic>,
            safety      => %r<safety>,
            description => %r<description>,
        );
    }
    @out.List;
}

#| 换行计数：Raku 把 CRLF 当作单个字素，`"\n"` 搜不到 CRLF，必须两者都数。
sub newline-count(Str:D $s --> Int:D) {
    $s.indices("\n").elems + $s.indices("\r\n").elems;
}

#| $pos 所在行的行首偏移（无换行返回 0；CRLF/LF 均按 1 个字素计）。
sub line-start-index(Str:D $text, Int:D $pos --> Int:D) {
    my Str $pre = $text.substr(0, $pos);
    my @c;
    my $lf = $pre.rindex("\n");
    @c.push($lf) if $lf.defined;
    my $crlf = $pre.rindex("\r\n");
    @c.push($crlf) if $crlf.defined;
    @c.elems ?? @c.max.Int + 1 !! 0;
}

#| $pos 之后最近的换行字素偏移（LF 或 CRLF；无则 Nil）。
sub next-newline-index(Str:D $text, Int:D $pos --> Int) {
    my Str $tail = $text.substr($pos);
    my @c;
    my $lf = $tail.index("\n");
    @c.push($lf) if $lf.defined;
    my $crlf = $tail.index("\r\n");
    @c.push($crlf) if $crlf.defined;
    return Nil unless @c.elems;
    $pos + @c.min.Int;
}

#| 文本位置（字素偏移）→ 0 基 line / character（按字符计，UTF-16 换算留给 LSP 层）。
sub pos-line-col(Str:D $text, Int:D $pos --> Hash:D) {
    my Str $pre = $text.substr(0, $pos);
    my Int $line = newline-count($pre);
    my Int $ls = line-start-index($text, $pos);
    %( line => $line, character => $pos - $ls );
}

#| TextEdit → JSON 友好记录（附 0 基 range，便于 LSP/编辑器消费）。
sub edit-record($e, Str:D $text, Str:D $file --> Hash:D) {
    my Bool $is-class = $e.defined && $e.WHAT === Reku::Edit::TextEdit;
    my Int $from = $is-class ?? $e.from !! $e<from>;
    my Int $to   = $is-class ?? $e.to   !! $e<to>;
    my Str $repl = $is-class ?? $e.replacement !! $e<replacement>;
    my Str $rule = $is-class ?? $e.rule !! ($e<rule> // '');
    my Str $safety = $is-class ?? $e.safety !! ($e<safety> // 'safe');
    my Str $msg  = $is-class ?? $e.message !! ($e<message> // '');
    my %start = pos-line-col($text, $from);
    my %end   = pos-line-col($text, $to);
    %(
        file        => $file,
        rule        => $rule,
        safety      => $safety,
        from        => $from,
        to          => $to,
        replacement => $repl,
        message     => $msg,
        range       => %(
            start => %( line => %start<line>, character => %start<character> ),
            end   => %( line => %end<line>, character => %end<character> ),
        ),
    );
}

#| 找到节点起点（origin.from）对应的 1 基行列；解析器与 lint Src 口径一致。
sub node-line-col($parsed, $node --> List:D) {
    my $o = $node.origin;
    return (0, 0) unless $o.defined;
    ($parsed.line-of($o.from) + 1, $parsed.column-of($o.from) + 1);
}

#| 计算删除一条 `use` 语句的安全区间：
#|   - 若该语句独占一行（前后仅空白，可含行尾 \r），连整行与换行一起删除；
#|   - 否则只删除 use 语句本体及紧随的 `;`（保留同行其他代码/注释）。
sub remove-span(Str:D $text, Int:D $from, Int:D $to --> List:D) {
    my Int $end = $to;
    my Int $i = $end;
    while $i < $text.chars {
        my Str $ch = $text.substr($i, 1);
        last unless $ch eq ' ' || $ch eq "\t";
        $i++;
    }
    if $i < $text.chars && $text.substr($i, 1) eq ';' {
        $end = $i + 1;
    }

    my Int $ls = line-start-index($text, $from);
    my $nl = next-newline-index($text, $end);
    my Int $le = $nl.defined ?? $nl.Int !! $text.chars;

    # 首行 BOM 不算语句前缀空白；删除整行时保留 BOM（从 BOM 之后删起）。
    my Int $content-start = $ls;
    if $ls == 0 && $text.starts-with("\x[FEFF]") {
        $content-start = 1;
    }
    my Str $prefix = $text.substr($content-start, $from - $content-start);
    my Str $suffix = $text.substr($end, $le - $end);
    my Bool $prefix-ok = so $prefix ~~ /^ \s* $/;
    my Bool $suffix-ok = so $suffix ~~ /^ \s* $/;
    if $prefix-ok && $suffix-ok {
        # 换行字素（LF 或 CRLF）在 Raku 里都占 1 个字符；整行删除包含它。
        my Int $del-to = $nl.defined ?? $le + 1 !! $le;
        return ($content-start, $del-to);
    }
    ($from, $end);
}

sub word-char(Str:D $ch --> Bool:D) {
    $ch.chars == 1 && $ch ~~ /^ <[A..Za..z0..9_]> $/;
}

sub ast-children($node --> List:D) {
    return ().List unless $node.defined;
    my @c;
    try { $node.visit-children(-> $ch { @c.push($ch) if $ch.defined }); }
    @c.List;
}

#| 纯字面量初始化器（保守：仅 *Literal 类型；字符串插值/调用/变量别名都 false）。
sub pure-literal-node($expr --> Bool:D) {
    return False unless $expr.defined;
    my Str $t = $expr.^name;
    $t.ends-with('Literal');
}

#| 目标模块是否为“纯声明模块”：加载它只注册声明，不执行可观察副作用。
#| 判定（宁漏勿误）：
#|   - 任何位置出现 phaser（BEGIN/CHECK/INIT/END/ENTER/LEAVE…）→ 非纯；
#|   - 任何位置出现 use/require（除语言版本 Statement::LanguageVersion）→ 非纯；
#|   - 出现 is export / is rw 之外的 trait → 非纯；
#|   - 顶层/包体语句只允许 Sub/Method/Submethod/包声明/字面量初始化的变量声明；
#|     子例程体不检查（未调用就不执行）。
sub module-pure-declarations(IO::Path $file --> Bool:D) {
    my $text = try { $file.slurp(:enc<utf8>) };
    return False unless $text.defined;
    my $parsed = try { Reku::Parse::parse($text, :name($file.Str)) };
    return False unless $parsed.defined;

    for $parsed.nodes -> $n {
        my Str $t = $n.^name;
        return False if $t.starts-with('RakuAST::StatementPrefix::Phaser::');
        return False if $t eq 'RakuAST::Statement::Use' || $t eq 'RakuAST::Statement::Require';
        if $t.starts-with('RakuAST::Trait::') {
            my Str $ot = $parsed.text-of($n).trim;
            return False unless $ot ~~ /^ 'is' \s+ [ 'export' | 'rw' ] <|w>/;
        }
    }

    my &check-statement;
    my &check-package-decl;

    my sub check-expression($expr --> Bool:D) {
        return False unless $expr.defined;
        my Str $t = $expr.^name;
        return True if $t eq any(<RakuAST::Sub RakuAST::Method RakuAST::Submethod>);
        if $t eq any(<RakuAST::Module RakuAST::Class RakuAST::Role RakuAST::Grammar RakuAST::Package>) {
            return check-package-decl($expr);
        }
        if $t eq 'RakuAST::VarDeclaration::Simple' {
            my $init = try { $expr.initializer };
            return True unless $init.defined;
            my $ex = try { $init.expression };
            return pure-literal-node($ex);
        }
        False;
    }

    &check-statement = sub ($st --> Bool:D) {
        return False unless $st.defined;
        my Str $t = $st.^name;
        return True if $t eq 'RakuAST::Statement::LanguageVersion';
        if $t eq 'RakuAST::Statement::Expression' {
            my @children = ast-children($st);
            return False unless @children.elems == 1;
            return check-expression(@children[0]);
        }
        False;
    };

    &check-package-decl = sub ($decl --> Bool:D) {
        my @lists;
        my sub grab($x) {
            return unless $x.defined;
            my Str $t = $x.^name;
            return if $t eq any(<RakuAST::Sub RakuAST::Method RakuAST::Submethod>);
            if $t eq 'RakuAST::StatementList' {
                @lists.push: $x;
                return;
            }
            for ast-children($x) -> $c { grab($c); }
        }
        grab($decl);
        return False unless @lists;
        for @lists -> $list {
            for ast-children($list) -> $st {
                return False unless check-statement($st);
            }
        }
        True;
    };

    my Bool $root-ok = False;
    for ast-children($parsed.ast) -> $c {
        next unless $c.^name eq 'RakuAST::StatementList';
        my Bool $ok = True;
        for ast-children($c) -> $st {
            unless check-statement($st) { $ok = False; last; }
        }
        $root-ok = $ok;
        last;
    }
    $root-ok;
}

#| 在项目 lib/ 下按模块名定位本地模块文件；找不到返回 Nil。
sub local-module-file(Str:D $root, Str:D $mod --> IO::Path) {
    return Nil unless $root.chars && $mod.chars;
    my $lib = $root.IO.add('lib');
    return Nil unless $lib.d;
    my Str $rel = $mod.split('::').join('/');
    for <rakumod pm6 pm> -> $ext {
        my $f = $lib.add("$rel.$ext");
        return $f if $f.f;
    }
    Nil;
}

#| 在 Call::Method 节点 span 内定位方法名 perl 的区间（仅 `.perl` 调用）。
sub perl-token-span(Str:D $text, $node --> List) {
    return (Nil, Nil) unless $node.defined && $node.origin.defined;
    my Int $ofrom = $node.origin.from;
    my Int $oto = $node.origin.to;
    return (Nil, Nil) if $ofrom < 0 || $oto > $text.chars || $oto <= $ofrom;
    my Str $span = $text.substr($ofrom, $oto - $ofrom);
    if $span eq 'perl' {
        return ($ofrom, $ofrom + 4);
    }
    my $idx = $span.index('.perl');
    if $idx.defined {
        my Int $after = $ofrom + $idx + 5;
        my Str $next = $after < $text.chars ?? $text.substr($after, 1) !! '';
        if !$next.chars || !word-char($next) {
            my Int $f = $ofrom + $idx + 1;
            return ($f, $f + 4);
        }
    }
    (Nil, Nil);
}

#| 根据 lint findings 与 AST 规划修复编辑（不应用、不落盘）。
#| 返回 { ok, edits => List of TextEdit, notes => List of Hash, error? }。
our sub plan-fixes(
    Str:D $text,
    @findings,
    Str:D :$name = 'fix.raku',
    Str:D :$root = '',
    :@rules,
    Bool :$include-review = True,
    --> Hash:D
) is export {
    my @selected = @rules.elems ?? @rules.List !! @RULE-ORDER.List;
    my %selected = @selected.map({ $_.Str => True });

    # 规划阶段会用 Reku::Parse 重新解析源码；use 本地模块时需要项目 lib 可见。
    if $root.chars {
        my $lib = $root.IO.add('lib');
        if $lib.d {
            CompUnit::RepositoryRegistry.use-repository(
                CompUnit::Repository::FileSystem.new(:prefix($lib.absolute.Str)));
        }
    }

    my $parsed = try { Reku::Parse::parse($text, :name($name)) };
    my $perr = $!;
    unless $parsed.defined {
        return %(
            ok    => False,
            edits => ().List,
            notes => ().List,
            error => "解析失败：{$name}\n" ~ ($perr.defined ?? $perr.message.Str !! ''),
        );
    }

    my @edits;
    my @notes;
    my %seen;
    my %pure-cache;

    for @findings -> $f {
        my Str $rule = ($f<rule> // '').Str;
        next unless (%selected{$rule});
        next unless (%FIX-RULES{$rule}:exists);
        my %meta = %FIX-RULES{$rule};
        my Str $safety = %meta<safety>;

        my Int $line = ($f<line> // 0).Int;
        my Int $col  = ($f<col> // 0).Int;
        my $edit;

        if $rule eq 'bind-then-write' || $rule eq 'prefer-bind' {
            my @nodes = $parsed.nodes.grep(-> $n {
                $n ~~ RakuAST::VarDeclaration::Simple
                    && $n.origin.defined
                    && node-line-col($parsed, $n)[0] == $line
                    && node-line-col($parsed, $n)[1] == $col
            }).List;
            my $node = @nodes[0];
            if !$node.defined {
                @notes.push: %( rule => $rule, line => $line, col => $col,
                                reason => '未定位到变量声明节点' );
                next;
            }
            my $init = $node.initializer;
            if !$init.defined || !$init.origin.defined {
                @notes.push: %( rule => $rule, line => $line, col => $col,
                                reason => '变量声明缺少初始化器或 origin' );
                next;
            }
            my Int $op-from = $init.origin.from;
            if $op-from < 0 || $op-from >= $text.chars {
                @notes.push: %( rule => $rule, line => $line, col => $col,
                                reason => '初始化器偏移越界' );
                next;
            }
            if $rule eq 'prefer-bind' {
                if $init.^name ne 'RakuAST::Initializer::Assign'
                   || $text.substr($op-from, 1) ne '=' {
                    @notes.push: %( rule => $rule, line => $line, col => $col,
                                    reason => '初始化器不是 = 赋值，跳过' );
                    next;
                }
                $edit = text-edit($op-from, $op-from + 1, ':=',
                    :file($name), :rule($rule), :safety($safety),
                    :message('未重绑定的 my 变量建议改为不可变绑定（review：请确认无 rw 依赖）'));
            }
            else {
                if $init.^name ne 'RakuAST::Initializer::Bind'
                   || $text.substr($op-from, 2) ne ':=' {
                    @notes.push: %( rule => $rule, line => $line, col => $col,
                                    reason => '初始化器不是 := 绑定，跳过' );
                    next;
                }
                $edit = text-edit($op-from, $op-from + 2, '=',
                    :file($name), :rule($rule), :safety($safety),
                    :message('值绑定后又改写，:= 改回 = 以恢复可写容器'));
            }
        }
        elsif $rule eq 'unused-use' {
            my @nodes = $parsed.nodes.grep(-> $n {
                $n ~~ RakuAST::Statement::Use
                    && $n.origin.defined
                    && node-line-col($parsed, $n)[0] == $line
                    && node-line-col($parsed, $n)[1] == $col
            }).List;
            my $node = @nodes[0];
            if !$node.defined {
                @notes.push: %( rule => $rule, line => $line, col => $col,
                                reason => '未定位到 use 语句节点' );
                next;
            }
            my ($from, $to) = remove-span($text, $node.origin.from, $node.origin.to);

            # 条件安全：目标模块仅纯声明（无 phaser/其他 use/顶层可执行语句）时
            # 删除未使用的 use 不改变加载期语义；否则保持 review。
            my Str $mod = try { $node.module-name.canonicalize } // '';
            my IO::Path $mfile = local-module-file($root, $mod);
            my Bool $pure = False;
            if $mfile.defined {
                my Str $ck = $mfile.Str;
                if %pure-cache{$ck}:exists {
                    $pure = %pure-cache{$ck};
                }
                else {
                    $pure = module-pure-declarations($mfile);
                    %pure-cache{$ck} = $pure;
                }
            }
            $safety = $pure ?? 'safe' !! 'review';
            my Str $msg = $pure
                ?? '删除未使用的本地 use 语句（目标模块仅纯声明，safe）'
                !! '删除未使用的本地 use 语句（目标模块可能有加载期副作用，review 需 --unsafe）';
            $edit = text-edit($from, $to, '',
                :file($name), :rule($rule), :safety($safety), :message($msg));
        }
        elsif $rule eq 'perl-to-raku' {
            my @nodes = $parsed.nodes.grep(-> $n {
                $n ~~ RakuAST::Call::Method
                    && $n.origin.defined
                    && node-line-col($parsed, $n)[0] == $line
                    && node-line-col($parsed, $n)[1] == $col
            }).List;
            my $node = @nodes[0];
            if !$node.defined {
                @notes.push: %( rule => $rule, line => $line, col => $col,
                                reason => '未定位到方法调用节点' );
                next;
            }
            my ($fpos, $tpos) = perl-token-span($text, $node);
            if !$fpos.defined || $fpos < 0 || $tpos > $text.chars
               || $text.substr($fpos, $tpos - $fpos) ne 'perl' {
                @notes.push: %( rule => $rule, line => $line, col => $col,
                                reason => '未在调用 span 内定位到 perl 方法名 token' );
                next;
            }
            $edit = text-edit($fpos.Int, $tpos.Int, 'raku',
                :file($name), :rule($rule), :safety($safety),
                :message('.perl 方法已弃用，改为 .raku'));
        }
        elsif $rule eq 'perl-var-to-raku' {
            my @nodes = $parsed.nodes.grep(-> $n {
                $n ~~ RakuAST::Var::Dynamic
                    && $n.origin.defined
                    && node-line-col($parsed, $n)[0] == $line
                    && node-line-col($parsed, $n)[1] == $col
            }).List;
            my $node = @nodes[0];
            if !$node.defined || $parsed.text-of($node) ne '$*PERL' {
                @notes.push: %( rule => $rule, line => $line, col => $col,
                                reason => '未定位到 $*PERL 动态变量节点' );
                next;
            }
            my Int $from = $node.origin.from;
            my Int $to = $node.origin.to;
            $edit = text-edit($from, $to, '$*RAKU',
                :file($name), :rule($rule), :safety($safety),
                :message('$*PERL 已弃用，改用 $*RAKU'));
        }

        if $edit.defined {
            # review 级仅在 include-review 时进入规划（--safe-only 排除）。
            next if $edit.safety eq 'review' && !$include-review;
            my Str $key = "{$edit.rule}:{$edit.from}:{$edit.to}:{$edit.replacement}";
            next if %seen{$key}++;
            @edits.push($edit);
        }
    }

    %( ok => True, edits => @edits.List, notes => @notes.List );
}

#| 应用 edits 并做语法验证；返回 {ok, syntax_ok, result, edits, skipped, error?}。
our sub fix-source(
    Str:D $text,
    @edits,
    Str:D :$name = 'fix.raku',
    Bool :$verify = True,
    --> Hash:D
) is export {
    my $res = apply-edits($text, @edits, :path($name));
    my Bool $syntax-ok = True;
    my Str $error = '';
    if $verify {
        my $p = try { Reku::Parse::parse($res.after, :name($name)) };
        my $e = $!;
        if !$p.defined {
            $syntax-ok = False;
            $error = $e.defined ?? $e.message.Str !! '解析失败';
        }
    }
    %(
        ok         => $syntax-ok,
        syntax_ok  => $syntax-ok,
        error      => $error,
        result     => $res,
        after      => $res.after,
        applied    => @($res.applied).elems,
        skipped    => @($res.skipped),
    );
}

sub finding-key($f --> Str:D) {
    ($f<rule> // '').Str ~ "\x1E" ~ ($f<msg> // '').Str;
}

sub count-by(@rows, &key --> Hash:D) {
    my %m;
    for @rows -> $r {
        my Str $k = key($r);
        %m{$k} = (%m{$k} // 0) + 1;
    }
    %m;
}

#| 单文件修复闭环：规划 →（按策略）应用 → 重新解析 → 重跑 lint 对比 → 幂等复检。
#| 不写盘；调用方按 write 选项落盘 after。
#| 策略：safe-only 排除 review；unsafe 允许应用 review；默认仅应用 safe，
#|       review 进入 suggested 供人工确认。
our sub fix-file(
    Str:D $text,
    @findings,
    Str:D :$name = 'fix.raku',
    Str:D :$root = '.',
    :@rules,
    Bool :$safe-only = False,
    Bool :$unsafe = False,
    Bool :$verify = True,
    --> Hash:D
) is export {
    my @selected = @rules.elems ?? @rules.List !! @RULE-ORDER.List;
    my Bool $apply-review = $unsafe && !$safe-only;

    my $plan = plan-fixes($text, @findings, :$name, :$root, :rules(@selected),
        :include-review(!$safe-only));
    unless $plan<ok> {
        return %(
            schema     => 'rakuast-json-1',
            ok         => False,
            kind       => 'fix',
            path       => $name,
            changed    => False,
            after      => $text,
            diff       => '',
            edits      => ().List,
            suggested  => ().List,
            skipped    => ().List,
            syntax_ok  => False,
            error      => ($plan<error> // '规划失败'),
            notes      => @($plan<notes> // ()),
            verification => %(
                ok => False, syntax_ok => False, lint_after_ok => False,
                no_new_findings => False, targeted_fixed => False,
                idempotent => False, edits_skipped => 0,
                new_findings => ().List, remaining => ().List,
                error => ($plan<error> // '规划失败'),
            ),
        );
    }

    my @all = @($plan<edits>);
    my @applicable = @all.grep(-> $e { ($e.safety eq 'safe') || $apply-review }).List;
    my @suggested  = @all.grep(-> $e { !(($e.safety eq 'safe') || $apply-review) }).List;
    my Bool $changed = ?@applicable.elems;

    my $fix-res = fix-source($text, @applicable, :$name);
    my Str $after = $fix-res<after>;
    my Bool $syntax-ok = ?$fix-res<syntax_ok>;
    my Int $skipped-n = @($fix-res<skipped>).elems;

    my %ver = %(
        ok              => $syntax-ok,
        syntax_ok       => $syntax-ok,
        lint_after_ok   => False,
        no_new_findings => False,
        targeted_fixed  => False,
        idempotent      => False,
        edits_skipped   => $skipped-n,
        new_findings    => ().List,
        remaining       => ().List,
        error           => ($fix-res<error> // ''),
    );

    my Str $ver-error = '';
    if $verify {
        if !$syntax-ok || !$changed {
            %ver<lint_after_ok>   = $syntax-ok && !$changed;
            %ver<no_new_findings> = $syntax-ok;
            %ver<targeted_fixed>  = $syntax-ok;
            %ver<idempotent>      = $syntax-ok;
            %ver<ok>              = $syntax-ok && $skipped-n == 0;
            %ver<error>           = $ver-error = ($fix-res<error> // ($skipped-n ?? '存在被跳过的编辑' !! ''));
        }
        else {
            my $after-f = try { Reku::Lint.new.lint-text($after, $name, :root($root.IO)) };
            my $lerr = $!;
            my @after-f = $after-f.defined ?? @($after-f) !! ();
            %ver<remaining> = @after-f.List;

            my %before-k = count-by(@findings, &finding-key);
            my %after-k  = count-by(@after-f, &finding-key);
            my %seen-k;
            my @new;
            for @after-f -> $f {
                my Str $k = finding-key($f);
                %seen-k{$k}++;
                if %seen-k{$k} > (%before-k{$k} // 0) {
                    @new.push($f);
                }
            }
            my Bool $parse-err-after = so @after-f.grep({ (.<rule> // '') eq 'parse-error' }).elems;
            my Bool $no-new = @new.elems == 0 && !$parse-err-after;

            my %applied-by-rule;
            for @applicable -> $e {
                %applied-by-rule{$e.rule} = (%applied-by-rule{$e.rule} // 0) + 1;
            }
            my %before-rule = count-by(@findings, -> $f { ($f<rule> // '').Str });
            my %after-rule  = count-by(@after-f, -> $f { ($f<rule> // '').Str });
            my Bool $targeted-ok = True;
            for %applied-by-rule.kv -> $rule, $n {
                my Int $left = (%after-rule{$rule} // 0);
                my Int $expect-max = (%before-rule{$rule} // 0) - $n;
                $targeted-ok = False if $left > $expect-max;
            }

            # 幂等复检：按“实际被应用的安全级别”重新规划，不应再有可应用编辑。
            my $replan = try {
                plan-fixes($after, @after-f, :$name, :$root, :rules(@selected),
                    :include-review($apply-review));
            };
            my $idem-ok = False;
            if $replan.defined && $replan<ok> {
                $idem-ok = @($replan<edits>).elems == 0;
            }
            elsif $after-f.defined {
                # 同进程二次 parse 可能撞已装载的 unit 包/导出符号（lint-text 把
                # 目标装进了当前进程）；退化为检查剩余诊断是否还有已应用规则的可修项。
                my $still-fixable = so @after-f.grep({
                    %applied-by-rule{($_.<rule> // '').Str}:exists
                });
                $idem-ok = !$still-fixable;
            }

            my Bool $lint-ok = $after-f.defined;
            my Bool $ok = $syntax-ok && $lint-ok && $no-new && $targeted-ok
                && $idem-ok && $skipped-n == 0 && !$parse-err-after;
            %ver<ok> = $ok;
            %ver<syntax_ok> = $syntax-ok;
            %ver<lint_after_ok> = $lint-ok;
            %ver<no_new_findings> = $no-new;
            %ver<targeted_fixed> = $targeted-ok;
            %ver<idempotent> = $idem-ok;
            %ver<new_findings> = @new.List;
            if !$ok {
                $ver-error = $lerr.defined
                    ?? "重跑 lint 失败：{$lerr.message.Str}"
                    !! ($parse-err-after ?? '修复后仍存在解析错误'
                        !! !$targeted-ok ?? '目标诊断未消失或出现同规则新增'
                        !! @new.elems ?? '修复引入了新诊断'
                        !! !$idem-ok ?? '修复不满足幂等性'
                        !! $skipped-n ?? '存在被跳过的编辑'
                        !! '验证失败');
                %ver<error> = $ver-error;
            }
        }
    }
    else {
        %ver<ok> = $syntax-ok;
        %ver<lint_after_ok> = True;
        %ver<no_new_findings> = True;
        %ver<targeted_fixed> = True;
        %ver<idempotent> = True;
    }

    my @skipped-rec = @($fix-res<skipped>).map(-> $s {
        my $e = $s<edit>;
        %(
            reason => ($s<reason> // '').Str,
            edit   => ($e.defined ?? edit-record($e, $text, $name) !! Nil),
        );
    }).List;

    my Bool $all-ok = $syntax-ok && ?(%ver<ok> // False);
    my Str $error = ($fix-res<error> // '').chars ?? $fix-res<error>.Str
        !! $ver-error.chars ?? $ver-error !! '';

    %(
        schema      => 'rakuast-json-1',
        ok          => ?$all-ok,
        kind        => 'fix',
        path        => $name,
        changed     => $changed,
        after       => $after,
        diff        => unified-diff($name, $text, $after),
        edits       => @applicable.map(-> $e { edit-record($e, $text, $name) }).List,
        suggested   => @suggested.map(-> $e { edit-record($e, $text, $name) }).List,
        skipped     => @skipped-rec,
        syntax_ok   => $syntax-ok,
        error       => $error,
        notes       => @($plan<notes> // ()),
        verification => %ver,
    );
}
