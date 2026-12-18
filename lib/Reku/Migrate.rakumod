use JSON::Fast;
use Reku::Parse;
use Reku::AST::Serialize;
use Reku::Edit;
use experimental :rakuast;

# =============================================================================
# Reku::Migrate —— Raku 6.e 迁移配方框架（安全自动改写 + review + report-only）。
#
# 已核实 6.e 变化与配方（每条 recipes() 记录 doc/safety/description）：
#   safe        perl-to-raku        .perl 方法调用 → .raku（Rakudo 2026.02 强制弃用）
#   safe        perl-var-to-raku    $*PERL → $*RAKU（6.e 弃用）
#   safe        perl-new-to-raku    Perl.new → Raku.new（Rakudo 2026.03 弃用）
#   report-only macro-removed       macro 声明在 6.e 移除；改写为 routine / AST 变换
#   report-only experimental-macros use experimental :macros 在 6.e 不可用
#   report-only p5tie-removed       use P5tie（CPAN Butterfly）在 6.e 禁用
#   report-only pm-extension        .pm 模块文件扩展名在 6.e 不再被搜索
#   report-only io-multipath-deprecated  unlink/rmdir/chmod/chown 多路径/旧签名弃用
#   report-only role-submethod      role 的 submethod 不再组合进 class（6.e 行为变化）
#
# 安全分级与 Reku::Fix 一致：
#   safe        默认 --write 可落盘；
#   review      生成补丁但需 --unsafe 才落盘（当前首批无 review 配方）；
#   report-only 只报告，不产出 TextEdit。
# =============================================================================
unit module Reku::Migrate;

sub word-char(Str:D $ch --> Bool:D) {
    $ch.chars == 1 && $ch ~~ /^ <[A..Za..z0..9_]> $/;
}

sub pos-line-col(Str:D $text, Int:D $pos --> Hash:D) {
    my Str $pre = $text.substr(0, $pos);
    my Int $line = $pre.indices("\n").elems + $pre.indices("\r\n").elems;
    my @nl;
    my $lf = $pre.rindex("\n");
    @nl.push($lf) if $lf.defined;
    my $crlf = $pre.rindex("\r\n");
    @nl.push($crlf) if $crlf.defined;
    my Int $ls = @nl.elems ?? @nl.max.Int + 1 !! 0;
    %( line => $line + 1, col => $pos - $ls + 1 );
}

my constant DOC-PERL         = 'Rakudo 2026.02 enforce deprecation of .perl (33f68d2c)';
my constant DOC-PERL-VAR     = 'Rakudo docs/ChangeLog: $*PERL warns from 6.e, use $*RAKU (11fd2d70)';
my constant DOC-PERL-NEW     = 'Rakudo commit baed60715f (2026-03): Deprecate Perl.new, use Raku.new';
my constant DOC-MACROS       = 'Raku/problem-solving#520 + Rakudo commit bd750d4 (disable macros in 6.e)';
my constant DOC-P5TIE        = 'Rakudo commit / Mainstreaming RakuAST (2026-08): P5tie disabled in 6.e';
my constant DOC-PM-EXT       = 'Rakudo ChangeLog 03f90b6c + Raku 6.e FAQ: .pm no longer searched in 6.e';
my constant DOC-IO-MULTIPATH = 'Rakudo PR #5485 / commit c87a764: deprecate multi-path unlink/rmdir/chmod/chown in 6.e';
my constant DOC-ROLE-SUB     = 'Raku 6.e FAQ §7: a role\'s submethods are no longer composed into the class';

#| 配方：把 .perl 方法调用改名为 .raku（Rakudo 2026.02 起 .perl 已弃用）。
#| 返回 Finding 列表：%(recipe, message, safety, from, to, replacement, doc, line, col)。
our sub recipe-perl-to-raku($doc, Str:D $source --> List:D) is export {
    my @findings;
    for @($doc<nodes>) -> $n {
        next unless $n<type> eq 'RakuAST::Call::Method';
        next unless (($n<fields><name> // '') eq 'perl');
        my $r = $n<range>;
        next unless $r.defined;
        my Int $from = $r<from>;
        my Int $to = $r<to>;
        my Str $span = $source.substr($from, $to - $from);
        my Int $f; my Int $t;
        if $span eq 'perl' {
            # Rakudo 2026.11：Call::Method 的 range 只覆盖方法名（不含点号）
            $f = $from;
            $t = $from + 4;
        }
        else {
            my $idx = $span.index('.perl');
            if $idx.defined {
                my Str $after = $span.substr($idx + 5, 1);
                if !$after.chars || !word-char($after) {
                    $f = $from + $idx + 1;
                    $t = $f + 4;
                }
            }
        }
        if $f.defined {
            my %lc = pos-line-col($source, $f);
            @findings.push: %(
                recipe      => 'perl-to-raku',
                message     => '.perl 方法已弃用，改为 .raku',
                safety      => 'safe',
                from        => $f,
                to          => $t,
                replacement => 'raku',
                line        => %lc<line>,
                col         => %lc<col>,
                doc         => DOC-PERL,
            );
        }
    }
    @findings.List;
}

#| 当前可用配方表（id / target / safety / since / description / doc）。
our sub recipes(--> List:D) is export {
    (
        %( id => 'perl-to-raku', target => '6.e', safety => 'safe',
           since => 'Rakudo 2026.02', doc => DOC-PERL,
           description => '.perl 方法调用 → .raku' ),
        %( id => 'perl-var-to-raku', target => '6.e', safety => 'safe',
           since => '6.e', doc => DOC-PERL-VAR,
           description => '$*PERL 动态变量 → $*RAKU' ),
        %( id => 'perl-new-to-raku', target => '6.e', safety => 'safe',
           since => 'Rakudo 2026.03', doc => DOC-PERL-NEW,
           description => 'Perl.new → Raku.new' ),
        %( id => 'macro-removed', target => '6.e', safety => 'report-only',
           since => '6.e', doc => DOC-MACROS,
           description => 'macro 声明在 6.e 移除；需改写为 routine 或 RakuAST 变换/slang' ),
        %( id => 'experimental-macros', target => '6.e', safety => 'report-only',
           since => '6.e', doc => DOC-MACROS,
           description => 'use experimental :macros 在 6.e 不可用' ),
        %( id => 'p5tie-removed', target => '6.e', safety => 'report-only',
           since => '6.e', doc => DOC-P5TIE,
           description => 'use P5tie 在 6.e 禁用；需改用 Raku 容器 API/Proxy' ),
        %( id => 'pm-extension', target => '6.e', safety => 'report-only',
           since => '6.e', doc => DOC-PM-EXT,
           description => '.pm 模块扩展名在 6.e 不再被搜索；改为 .rakumod/.pm6' ),
        %( id => 'io-multipath-unlink', target => '6.e', safety => 'review',
           since => '6.e', doc => DOC-IO-MULTIPATH,
           description => 'unlink/rmdir 多路径调用 → (@paths).grep(*.IO.unlink/rmdir)（review：需 --unsafe）' ),
        %( id => 'io-multipath-deprecated', target => '6.e', safety => 'report-only',
           since => '6.e', doc => DOC-IO-MULTIPATH,
           description => 'chmod/chown 多路径或旧签名在 6.e 弃用（report-only）' ),
        %( id => 'role-submethod', target => '6.e', safety => 'report-only',
           since => '6.e', doc => DOC-ROLE-SUB,
           description => 'role 的 submethod 不再组合进 class；改由 class 提供或迁出' ),
    ).List;
}

my constant RECIPE-IDS = <perl-to-raku perl-var-to-raku perl-new-to-raku
    macro-removed experimental-macros p5tie-removed pm-extension
    io-multipath-unlink io-multipath-deprecated role-submethod>;

sub mk-report(
    Str:D $recipe,
    Str:D $msg,
    Str:D $doc,
    Int :$line = 1,
    Int :$col = 1,
    --> Hash:D
) {
    %(
        recipe  => $recipe,
        message => $msg,
        safety  => 'report-only',
        line    => $line,
        col     => $col,
        doc     => $doc,
    );
}

#| 词法配方（不依赖解析；macro/P5tie/experimental-macros 在 Rakudo 2026.11 常直接
#| parse fail）。先把注释和引号字符串内容替换为空格以保留行列；保守近似，仅 report-only。
sub sanitize-source(Str:D $text --> Str:D) {
    my @c = $text.comb;
    my Int $n = @c.elems;
    my Str $state = 'normal';    # normal | single | double | line
    my Int $i = 0;
    while $i < $n {
        my Str $ch = @c[$i];
        my Bool $is-nl = $ch eq "\n" || $ch eq "\r\n";
        if $state eq 'line' {
            if $is-nl { $state = 'normal' }
            else { @c[$i] = ' ' }
            $i++; next;
        }
        if $state eq 'single' {
            if $ch eq '\\' {
                @c[$i] = ' ';
                if $i + 1 < $n && !(@c[$i + 1] eq "\n" || @c[$i + 1] eq "\r\n") {
                    @c[$i + 1] = ' ';
                    $i++;
                }
                $i++; next;
            }
            if $ch eq "'" { $state = 'normal'; @c[$i] = ' ' }
            elsif !$is-nl { @c[$i] = ' ' }
            $i++; next;
        }
        if $state eq 'double' {
            if $ch eq '\\' {
                @c[$i] = ' ';
                if $i + 1 < $n && !(@c[$i + 1] eq "\n" || @c[$i + 1] eq "\r\n") {
                    @c[$i + 1] = ' ';
                    $i++;
                }
                $i++; next;
            }
            if $ch eq '"' { $state = 'normal'; @c[$i] = ' ' }
            elsif !$is-nl { @c[$i] = ' ' }
            $i++; next;
        }
        if $ch eq '#' { $state = 'line'; @c[$i] = ' ' }
        elsif $ch eq "'" { $state = 'single'; @c[$i] = ' ' }
        elsif $ch eq '"' { $state = 'double'; @c[$i] = ' ' }
        $i++;
    }
    @c.join;
}

sub lexical-findings(Str:D $text, Str:D $name, %sel --> List:D) {
    my @out;
    if %sel<pm-extension> && $name.lc.ends-with('.pm') {
        @out.push: mk-report('pm-extension',
            '.pm 模块文件扩展名在 6.e 不再被搜索；请重命名为 .rakumod 或 .pm6',
            DOC-PM-EXT, :line(1), :col(1));
    }
    my $san = sanitize-source($text);
    for $san.lines.kv -> $idx, $line {
        my Int $ln = $idx + 1;
        if %sel<macro-removed> && $line ~~ /^ \s* 'macro' \s+ [ \w | '-' ]+ / {
            my Int $col = (($line.index('macro') // 0) + 1);
            @out.push: mk-report('macro-removed',
                'macro 声明在 6.e 移除；需改写为普通 routine，或使用 RakuAST 变换/slang 方案',
                DOC-MACROS, :line($ln), :col($col));
        }
        if %sel<experimental-macros>
           && $line ~~ /^ \s* 'use' \s+ 'experimental' \s+ ':macros' / {
            my Int $col = (($line.index('use') // 0) + 1);
            @out.push: mk-report('experimental-macros',
                'use experimental :macros 在 6.e 不可用；移除 pragma 并改写 macro',
                DOC-MACROS, :line($ln), :col($col));
        }
        if %sel<p5tie-removed> && $line ~~ /^ \s* 'use' \s+ 'P5tie' <|w>/ {
            my Int $col = (($line.index('use') // 0) + 1);
            @out.push: mk-report('p5tie-removed',
                'use P5tie 在 6.e 禁用；请改用 Raku 容器 API 或 Proxy 等原生机制',
                DOC-P5TIE, :line($ln), :col($col));
        }
    }
    @out.List;
}

#| AST 配方：$*PERL → $*RAKU（safe）。
sub ast-recipe-perl-var($parsed, Str:D $text --> List:D) {
    my @out;
    for $parsed.nodes -> $n {
        next unless $n.^name eq 'RakuAST::Var::Dynamic';
        next unless $parsed.text-of($n) eq '$*PERL';
        my Int $from = $n.origin.from;
        my Int $to = $n.origin.to;
        my %lc = pos-line-col($text, $from);
        @out.push: %(
            recipe => 'perl-var-to-raku',
            message => '$*PERL 已弃用，改用 $*RAKU',
            safety => 'safe', from => $from, to => $to, replacement => '$*RAKU',
            line => %lc<line>, col => %lc<col>, doc => DOC-PERL-VAR,
        );
    }
    @out.List;
}

#| AST 配方：Perl.new → Raku.new（safe）。跳过文件自定义 Perl 包/类，
#| 跳过方法名位置的 Perl（$x.Perl.new）与 Foo::Perl.new。
sub ast-recipe-perl-new($parsed, Str:D $text --> List:D) {
    for $parsed.nodes -> $decl {
        next unless $decl.^name eq any(<RakuAST::Class RakuAST::Module RakuAST::Role
                                        RakuAST::Grammar RakuAST::Package>);
        my $nm = try { $decl.name.canonicalize } // '';
        return ().List if $nm eq 'Perl';
    }
    my @out;
    for $parsed.nodes -> $n {
        next unless $n.^name eq 'RakuAST::Name';
        next unless $parsed.text-of($n) eq 'Perl';
        my $o = $n.origin;
        next unless $o.defined;
        my Int $from = $o.from;
        my Int $to = $o.to;
        my Str $before = $from > 0 ?? $text.substr($from - 1, 1) !! '';
        next if $before eq '.' || $before eq ':';
        my Str $after = $text.substr($to);
        next unless $after ~~ /^ \s* '.' \s* 'new' <|w>/;
        my %lc = pos-line-col($text, $from);
        @out.push: %(
            recipe => 'perl-new-to-raku',
            message => 'Perl.new 已弃用，改用 Raku.new',
            safety => 'safe', from => $from, to => $to, replacement => 'Raku',
            line => %lc<line>, col => %lc<col>, doc => DOC-PERL-NEW,
        );
    }
    @out.List;
}

#| AST 配方：
#|   - unlink/rmdir 多路径（纯位置参数）→ review 补丁：`(args).grep(*.IO.unlink/rmdir)`；
#|   - chmod/chown 多路径/旧签名 → report-only（签名变化不宜机械改写）。
sub ast-recipe-io-multipath($parsed, Str:D $text --> List:D) {
    my @out;
    for $parsed.nodes -> $n {
        my Str $t = $n.^name;
        next unless $t eq 'RakuAST::Call::Name' || $t eq 'RakuAST::Call::Name::WithoutParentheses';
        my $fname = try { $n.name.canonicalize } // next;
        next unless $fname eq any(<unlink rmdir chmod chown>);
        my $args = try { $n.args };
        next unless $args.defined;
        my @children;
        $args.visit-children(-> $c { @children.push($c) if $c.defined; });
        # 排除命名参数（如 6.e 新式 chmod 'a', :mode(0o755) 只有一个位置参数）
        my Bool $has-named = so @children.grep({ $_.^name.starts-with('RakuAST::ColonPair') }).elems;
        my @pos = @children.grep({ !$_.^name.starts-with('RakuAST::ColonPair') }).List;
        next unless @pos.elems >= 2;
        my $o = $n.origin;
        next unless $o.defined;
        my %lc = pos-line-col($text, $o.from);

        if $fname eq any(<unlink rmdir>) && !$has-named {
            my $ao = $args.origin;
            next unless $ao.defined;
            my Int $af = $ao.from.Int;
            my Int $at = $ao.to.Int;
            my Str $arg-text = $text.substr($af, $at - $af);
            my Str $meth = $fname eq 'unlink' ?? 'unlink' !! 'rmdir';
            my Str $repl = "({$arg-text}).grep(*.IO.{$meth})";
            @out.push: %(
                recipe => 'io-multipath-unlink',
                message => "$fname 多路径调用可改为逐路径 IO 方法（review：请确认返回值使用方式与副作用）",
                safety => 'review',
                from => $o.from.Int, to => $o.to.Int, replacement => $repl,
                line => %lc<line>, col => %lc<col>, doc => DOC-IO-MULTIPATH,
            );
        }
        else {
            @out.push: mk-report('io-multipath-deprecated',
                "$fname 在 6.e 中弃用多路径/旧签名形式；请改用逐路径 IO 方法（如 \@paths.grep(*.IO.unlink) / .chmod）",
                DOC-IO-MULTIPATH, :line(%lc<line>), :col(%lc<col>));
        }
    }
    @out.List;
}

#| AST 配方：role 内含 submethod（6.e 不再组合进 class）→ report-only。
sub ast-recipe-role-submethod($parsed, Str:D $text --> List:D) {
    my @out;
    for $parsed.nodes -> $role {
        next unless $role.^name eq 'RakuAST::Role';
        my $ro = $role.origin;
        next unless $ro.defined;
        for $parsed.nodes -> $sm {
            next unless $sm.^name eq 'RakuAST::Submethod';
            my $so = $sm.origin;
            next unless $so.defined;
            next unless $so.from >= $ro.from && $so.to <= $ro.to;
            my %lc = pos-line-col($text, $so.from);
            @out.push: mk-report('role-submethod',
                'role 的 submethod 在 6.e 不再组合进 class；请移到具体 class，或改用普通 method/BUILD/TWEAK',
                DOC-ROLE-SUB, :line(%lc<line>), :col(%lc<col>));
        }
    }
    @out.List;
}

#| 扫描源码，返回 findings（不落盘）。parse 失败时仍运行不依赖解析的词法配方
#| （macro/P5tie 等），并保留 stage=parse/error（ok=false，不应用编辑）。
our sub migrate-findings(
    Str:D $text,
    Str:D :$name = 'migrate.raku',
    Str:D :$target = '6.e',
    Str:D :$rules = '',
    --> Hash:D
) is export {
    die "不支持的 target：$target（当前支持 6.e）" unless $target eq '6.e';
    my @all-ids = recipes().map(*<id>).List;
    my %known = @all-ids.map({ $_ => True });
    my @selected = $rules.chars
        ?? $rules.split(',').map(*.trim).grep(*.chars).unique.List
        !! @all-ids;
    for @selected -> $r {
        die "未知 recipe：$r（可用：{@all-ids.join(', ')}）" unless %known{$r};
    }
    my %sel = @selected.map({ $_ => True });

    my $parsed = try { Reku::Parse::parse($text, :name($name)) };
    my $perr = $!;
    my Bool $parse-ok = ?$parsed.defined;
    my @findings;
    if $parse-ok {
        my $doc = serialize($parsed);
        my Bool $custom-perl = False;
        for $parsed.nodes -> $m {
            next unless $m.^name eq 'RakuAST::Method';
            my $mn = try { $m.name.canonicalize } // next;
            $custom-perl = True if $mn eq 'perl';
        }
        @findings.push: |recipe-perl-to-raku($doc, $text)
            if %sel<perl-to-raku> && !$custom-perl;
        @findings.push: |ast-recipe-perl-var($parsed, $text) if %sel<perl-var-to-raku>;
        @findings.push: |ast-recipe-perl-new($parsed, $text) if %sel<perl-new-to-raku>;
        @findings.push: |ast-recipe-io-multipath($parsed, $text)
            if %sel<io-multipath-unlink> || %sel<io-multipath-deprecated>;
        @findings.push: |ast-recipe-role-submethod($parsed, $text) if %sel<role-submethod>;
    }
    @findings.push: |lexical-findings($text, $name, %sel);

    my %by-recipe;
    for @findings -> $f { %by-recipe{$f<recipe>}++ }
    my %out = %(
        schema        => 'rakuast-json-1',
        ok            => $parse-ok,
        kind          => 'migrate',
        target        => $target,
        source        => $name,
        findings      => @findings.List,
        count         => @findings.elems,
        recipe_counts => %by-recipe,
    );
    if !$parse-ok {
        %out<stage> = 'parse';
        %out<error> = $perr.defined ?? $perr.message.Str !! '解析失败';
    }
    %out;
}

#| 扫描并应用：默认只应用 safe 编辑；review 进 suggested，需 --unsafe 才应用；
#| report-only 只报告。--safe-only 仅保留 safe 配方 findings。
our sub migrate-source(
    Str:D $text,
    Str:D :$name = 'migrate.raku',
    Str:D :$target = '6.e',
    Str:D :$rules = '',
    Bool :$safe-only = False,
    Bool :$unsafe = False,
    --> Hash:D
) is export {
    my $found = migrate-findings($text, :$name, :$target, :$rules);
    return $found unless $found<ok>;

    my @selected = @($found<findings>);
    @selected = @selected.grep({ (.<safety> // '').Str eq 'safe' }).List if $safe-only;

    my @applicable = @selected.grep(-> $f {
        my Str $s = ($f<safety> // '').Str;
        my Bool $has-edit = $f<from>.defined && $f<to>.defined && $f<replacement>.defined;
        $has-edit && ($s eq 'safe' || ($unsafe && $s eq 'review'));
    }).List;
    my @suggested = $unsafe
        ?? ().List
        !! @selected.grep(-> $f {
        (($f<safety> // '').Str eq 'review') && $f<replacement>.defined;
    }).List;
    my @report = @selected.grep({ (.<safety> // '').Str eq 'report-only' }).List;
    my %by-recipe;
    for @selected -> $f { %by-recipe{$f<recipe>}++ }

    # 无实际编辑（scan/check 或只有 review/report-only）：不再二次 parse。
    # 二次 parse 会撞 Reku::Parse 的包清理/已加载依赖状态（RakuPM::HTTP 等），
    # 对只读扫描没有意义；返回与 fix-source(空 edits) 等价的契约字段。
    if !@applicable.elems {
        return %(
            schema        => 'rakuast-json-1',
            ok            => True,
            kind          => 'migrate',
            target        => $target,
            source        => $name,
            findings      => @selected.List,
            count         => @selected.elems,
            recipe_counts => %by-recipe,
            applied       => 0,
            skipped       => ().List,
            suggested     => @suggested.List,
            report_only   => @report.List,
            changed       => False,
            after         => $text,
            diff          => '',
            syntax_ok     => True,
            error         => '',
        );
    }

    my @edits = @applicable.map(-> $f {
        text-edit($f<from>.Int, $f<to>.Int, $f<replacement>.Str,
            :file($name), :rule($f<recipe>.Str), :safety($f<safety>.Str),
            :message($f<message>.Str))
    }).List;
    require Reku::Fix;
    my $fix = Reku::Fix::fix-source($text, @edits, :name($name));
    my $res = $fix<result>;

    %(
        schema        => 'rakuast-json-1',
        ok            => $fix<ok>,
        kind          => 'migrate',
        target        => $target,
        source        => $name,
        findings      => @selected.List,
        count         => @selected.elems,
        recipe_counts => %by-recipe,
        applied       => $fix<applied>,
        skipped       => $fix<skipped>,
        suggested     => @suggested.List,
        report_only   => @report.List,
        changed       => $res.after ne $text,
        after         => $res.after,
        diff          => unified-diff($name, $text, $res.after),
        syntax_ok     => $fix<syntax_ok>,
        error         => $fix<error>,
    );
}
