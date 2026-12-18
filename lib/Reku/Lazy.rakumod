# =============================================================================
# Reku::Lazy —— P4 延迟加载 codemod（保守版）。
#
# 规则（仅自动应用确定安全的形态）：
#   - 顶层独立 `use Mod;`（Mod 必须是工作区模块）；
#   - Mod 没有 exported/default_export 符号（require 不会 import）；
#   - Mod 不含 BEGIN/CHECK/INIT 编译期副作用；
#   - 文件内对 Mod 的引用全部是 routine body 内的 `Mod::name(...)` 限定调用
#     （无类型引用 / 顶层引用 / 动态 EVAL/::()）；
#   - 将 `use Mod;` 行移除，并在每个使用它的 routine `{` 后插入 `require Mod;`。
# 其他情况（导出符号 / 编译期副作用 / 类型引用 / 顶层引用 / 未引用等）只产出
# review 候选与原因，不自动编辑。
# =============================================================================
unit module Reku::Lazy;

use JSON::Fast;
use Reku::Workspace;
use Reku::Edit;

my constant VERIFY-DRIVER = q:to/DRIVER/;
use Reku::Parse;
use JSON::Fast;
my @a = @*ARGS;
my Str $root = @a.shift;
my Str $rel = @a.shift;
my Str $tmpfile = @a.shift;
my IO::Path $root-io = $root.IO.absolute.IO;
my IO::Path $lib = $root-io.add('lib');
if $lib.d {
    CompUnit::RepositoryRegistry.use-repository(
        CompUnit::Repository::FileSystem.new(:prefix($lib.absolute.Str)));
}
chdir($root-io.Str);
my $*PROGRAM = $root-io.add($rel);
my $text = try { $tmpfile.IO.slurp(:enc('utf8')) };
my $p;
my $perr;
if $text.defined {
    $p = try { Reku::Parse::parse($text, :name($rel)) };
    $perr = $!;
}
else {
    $perr = 'verify temp file unreadable';
}
my Bool $ok = ?$p.defined;
my Str $err = $ok ?? '' !! ($perr.defined ?? $perr.message.Str !! '解析失败');
say to-json(%( ok => $ok, error => $err ));
DRIVER

sub rm-tree(IO::Path $d) {
    return unless $d.e;
    for $d.dir -> $c { $c.d ?? rm-tree($c) !! (try $c.unlink) }
    try $d.rmdir;
}

sub line-bounds(Str:D $text, Int:D $pos --> Hash:D) {
    my Int $p = $pos < 0 ?? 0 !! ($pos > $text.chars ?? $text.chars !! $pos);
    my $ls = $p > 0 ?? $text.rindex("\n", $p - 1) !! Nil;
    my $le = $text.index("\n", $p);
    %(
        start => $ls.defined ?? $ls.Int + 1 !! 0,
        end   => $le.defined ?? $le.Int !! $text.chars,
    );
}

sub line-of-pos(Str:D $text, Int:D $pos --> Int:D) {
    $text.substr(0, $pos).indices("\n").elems + 1;
}

sub doc-maps($doc --> Hash:D) {
    my %by-id;
    my %chi;
    for @($doc<nodes>) -> %n {
        my Str $id = (%n<id> // '').Str;
        next unless $id.chars;
        %by-id{$id} = %n;
        my $p = %n<parent>;
        %chi{$p.Str}.push(%n) if $p.defined;
    }
    %( by-id => %by-id, chi => %chi );
}

#| 顶层 `use Mod;` 节点（parent StatementList -> CompUnit）。
sub top-level-uses(Str:D $text, $doc, %by-id, %chi --> List:D) {
    my @out;
    for @($doc<nodes>) -> %n {
        next unless (%n<type> // '') eq 'RakuAST::Statement::Use';
        my $par = %n<parent>;
        next unless $par.defined && (%by-id{$par.Str}:exists);
        my %pl = %by-id{$par.Str};
        next unless (%pl<type> // '') eq 'RakuAST::StatementList';
        my $gp = %pl<parent>;
        next unless $gp.defined && (%by-id{$gp.Str}:exists);
        next unless (%by-id{$gp.Str}<type> // '') eq 'RakuAST::CompUnit';

        my Str $mod = '';
        for @(%chi{%n<id>.Str} // ()) -> %c {
            if (%c<type> // '') eq 'RakuAST::Name' {
                $mod = (%c<fields><name> // '').Str;
                last if $mod.chars;
            }
        }
        next unless $mod.chars;
        my $r = %n<range>;
        next unless $r.defined;
        my Int $from = $r<from>.Int;
        my %lb = line-bounds($text, $from);
        my Str $line-text = $text.substr(%lb<start>, %lb<end> - %lb<start>).trim;
        @out.push: %(
            module => $mod, from => $from, to => $r<to>.Int,
            line => line-of-pos($text, $from),
            standalone => ($line-text eq "use {$mod};"),
            line_start => %lb<start>.Int, line_end => %lb<end>.Int,
            line_text => $line-text,
        );
    }
    @out.List;
}

#| routine（Sub/Method/Submethod）及其 Blockoid body 范围。
sub routine-ranges(Str:D $text, $doc, %by-id, %chi --> List:D) {
    my @out;
    for @($doc<nodes>) -> %n {
        my Str $t = (%n<type> // '').Str;
        next unless $t eq any(<RakuAST::Sub RakuAST::Method RakuAST::Submethod>);
        my $r = %n<range>;
        next unless $r.defined;
        my $body;
        for @(%chi{%n<id>.Str} // ()) -> %c {
            next unless (%c<type> // '') eq 'RakuAST::Blockoid';
            my $br = %c<range>;
            if $br.defined {
                $body = $br;
                last;
            }
        }
        next unless $body.defined;
        my Int $from = $r<from>.Int;
        my %lb = line-bounds($text, $from);
        my Str $pre = $text.substr(%lb<start>, $from - %lb<start>);
        my Str $indent = ($pre ~~ /^ (\s*) /) ?? ~$0 !! '';
        my Str $name = (%n<fields><name> // '').Str;
        $name = '(anon)' unless $name.chars;
        @out.push: %(
            id => %n<id>.Str, name => $name,
            kind => $t eq 'RakuAST::Sub' ?? 'sub' !! $t eq 'RakuAST::Method' ?? 'method' !! 'submethod',
            from => $from, to => $r<to>.Int,
            body_from => $body<from>.Int, body_to => $body<to>.Int,
            indent => $indent ~ '    ',
        );
    }
    @out.List;
}

sub routine-body-at(@routines, Int:D $pos --> Hash) {
    my @hits = @routines.grep({ .<body_from> <= $pos && $pos < .<body_to> }).List;
    return Nil unless @hits.elems;
    my @sorted = @hits.sort({ ($^a<body_to> - $^a<body_from>) <=> ($^b<body_to> - $^b<body_from>) }).List;
    %(@sorted[0]);
}

sub module-has-compile-effects($doc --> Bool:D) {
    for @($doc<nodes> // ()) -> %n {
        my Str $t = (%n<type> // '').Str;
        return True if $t.starts-with('RakuAST::StatementPrefix::Phaser::');
    }
    False;
}

#| 生成延迟加载计划（不写盘；changed 文件带 after/diff，并在子进程验证语法）。
our sub lazy-workspace(Str:D $root --> Hash:D) is export {
    my $root-io = $root.IO.absolute.IO;
    die "路径不存在：$root" unless $root-io.e;
    my $scan = Reku::Workspace.new.scan($root-io.Str);
    my @parse-errors = @($scan<parse_errors> // ());
    if @parse-errors.elems {
        my %pe = %(@parse-errors[0]);
        return %(
            schema => 'rakuast-json-1', ok => False, kind => 'lazy',
            stage => (%pe<stage> // 'parse'), error => (%pe<error> // '解析失败'),
            results => ().List,
        );
    }

    my %modules = %($scan<modules> // %());
    my %files-by-rel;
    for @($scan<files>) -> %pf { %files-by-rel{%pf<rel>} = %pf; }
    my %refs-by-file;
    for @($scan<references>) -> %r { %refs-by-file{%r<file>}.push(%r); }
    my %symbols-by-pkg;
    for @($scan<symbols>) -> %s { %symbols-by-pkg{%s<package>}.push(%s); }

    my @results;
    my Int $auto-total = 0;
    my Int $review-total = 0;

    for @($scan<files>) -> %pf {
        my Str $abs = %pf<file>;
        my Str $rel = %pf<rel>;
        my Str $text = %pf<text>;
        my $doc = %pf<doc>;
        my %dm = doc-maps($doc);
        my %by-id = %(%dm<by-id>);
        my %chi = %(%dm<chi>);
        my @uses = top-level-uses($text, $doc, %by-id, %chi);
        next unless @uses.elems;
        my @routines = routine-ranges($text, $doc, %by-id, %chi);

        my Bool $dynamic = $text.contains('EVAL') || $text.contains('::(') || $text.contains('MONKEY');
        my %use-count;
        for @uses -> %u { %use-count{%u<module>}++ }

        my @candidates;
        my @auto-edits;
        my %insertions;   # body_from => { from, indent, modules => [] }

        for @uses -> %u {
            my Str $mod = %u<module>;
            my Str $mod-rel = (%modules{$mod} // '').Str;
            next unless $mod-rel.chars;
            my %cand = %(
                file => $rel, module => $mod, action => 'review',
                use_line => %u<line>.Int, reasons => (), routines => (),
            );
            my @reasons;

            if $mod-rel eq $rel {
                @reasons.push: '模块 use 自身，跳过';
            }
            elsif !(%files-by-rel{$mod-rel}:exists) {
                @reasons.push: "找不到模块文件：{$mod-rel}";
            }
            elsif $dynamic {
                @reasons.push: '文件含 EVAL/::(/MONKEY 动态查名，保守不自动改';
            }
            elsif (%use-count{$mod} // 0) > 1 {
                @reasons.push: "同一模块在文件内有 {%use-count{$mod}} 处 use，保守不自动改";
            }
            elsif !%u<standalone> {
                @reasons.push: 'use 语句不是独立行（或带参数/注释），无法安全移除';
            }
            else {
                my @exports = @(%symbols-by-pkg{$mod} // ()).grep(-> $s {
                    ($s<exported> // False) || ($s<default_export> // False);
                }).List;
                if @exports.elems {
                    @reasons.push: "模块 {$mod} 导出了 {@exports.elems} 个符号（require 不会自动 import，需人工确认）";
                }
                my $mrec = %files-by-rel{$mod-rel};
                if module-has-compile-effects($mrec<doc>) {
                    @reasons.push: '模块含编译期副作用（BEGIN/CHECK/INIT），延迟加载会改变执行时机';
                }
                if !@reasons.elems {
                    my @modrefs = @(%refs-by-file{$abs} // ()).grep(-> $r {
                        my Str $k = ($r<kind> // '').Str;
                        my Str $n = ($r<name> // '').Str;
                        ($k eq 'qualified-call' && $n.starts-with($mod ~ '::'))
                            || ($k eq 'type-ref' && ($n eq $mod || $n.starts-with($mod ~ '::')));
                    }).List;
                    if !@modrefs.elems {
                        @reasons.push: '文件未引用模块，无法确定延迟加载点（可能只为副作用，需人工确认）';
                    }
                    else {
                        my %bodies;
                        for @modrefs -> %r {
                            if (%r<kind> // '') eq 'type-ref' {
                                @reasons.push: "存在类型引用 {%r<name>}（编译期解析），不能改为运行期 require";
                                last;
                            }
                            my $rb = routine-body-at(@routines, %r<from>.Int);
                            unless $rb.defined {
                                @reasons.push: "存在顶层/非 routine body 内引用 {%r<name>}，延迟加载无收益或不安全";
                                last;
                            }
                            %bodies{$rb<id>} = $rb;
                        }
                        if !@reasons.elems {
                            my @rnames = %bodies.values.map(*<name>).unique.sort.List;
                            %cand<action> = 'auto';
                            %cand<routines> = @rnames.List;
                            %cand<suggestion> = "移除 use {$mod}; 并在 routine(" ~ @rnames.join(', ') ~ ") 开头 require {$mod};";

                            my Int $rm-end = %u<line_end>.Int;
                            $rm-end++ if $text.substr($rm-end, 1) eq "\n";
                            my %use-edit = %(
                                from => %u<line_start>.Int, to => $rm-end,
                                replacement => '', kind => 'remove-use', module => $mod,
                                reason => %cand<suggestion>,
                            );
                            @auto-edits.push: %use-edit;
                            for %bodies.values -> %rb {
                                my Str $bf = (%rb<body_from> // 0).Int.Str;
                                my %ins = %insertions{$bf} // %(
                                    from => (%rb<body_from> // 0).Int + 1,
                                    indent => (%rb<indent> // '    ').Str,
                                    modules => [],
                                );
                                @(%ins<modules>).push($mod) unless $mod (elem) @(%ins<modules>);
                                %insertions{$bf} = %ins;
                            }
                        }
                    }
                }
            }

            if %cand<action> eq 'auto' {
                $auto-total++;
            }
            else {
                %cand<reasons> = @reasons.unique.List;
                $review-total++;
            }
            @candidates.push(%cand);
        }
        next unless @candidates.elems;

        my @all-edits = @auto-edits.List;
        for %insertions.values -> %ins {
            my @mods = @(%ins<modules>).List;
            my Str $repl = @mods.map({ "\n" ~ %ins<indent> ~ "require {$_};" }).join('');
            @all-edits.push: %(
                from => %ins<from>.Int, to => %ins<from>.Int,
                replacement => $repl, kind => 'insert-require',
                module => @mods.join(','),
                reason => '在 routine 开头 require',
            );
        }

        if @all-edits.elems {
            my @tedits = @all-edits.map(-> %e {
                text-edit(%e<from>.Int, %e<to>.Int, %e<replacement>.Str,
                    :file($abs), :rule('lazy'), :safety('review'),
                    :message((%e<reason> // 'lazy codemod').Str));
            }).List;
            my $applied = apply-edits($text, @tedits, :path($abs));
            if $applied.after ne $text {
                @results.push: %(
                    file => $rel, abs => $abs, changed => True,
                    candidates => @candidates.List, edits => @all-edits.List,
                    after => $applied.after,
                    diff => unified-diff($abs, $text, $applied.after),
                    syntax_ok => False, error => '',
                );
            }
            else {
                @results.push: %(
                    file => $rel, abs => $abs, changed => False,
                    candidates => @candidates.List, edits => ().List,
                    diff => '', syntax_ok => True, error => '',
                );
            }
        }
        else {
            @results.push: %(
                file => $rel, abs => $abs, changed => False,
                candidates => @candidates.List, edits => ().List,
                diff => '', syntax_ok => True, error => '',
            );
        }
    }

    # 语法验证：修改后的文本写临时文件，用干净子进程（注册项目 lib）重新 Parse。
    my @changed = @results.grep({ .<changed> }).List;
    my Bool $all-ok = True;
    if @changed.elems {
        my $vd = $*TMPDIR.add("reku-lazy-verify-{$*PID}-" ~ now.floor.Int);
        $vd.mkdir;
        LEAVE { try rm-tree($vd) }
        my Str $reku-lib = $?FILE.IO.parent.parent.Str;
        for @changed -> %fr {
            my Str $tmp = $vd.add((%fr<abs>.Str.subst(/<-[A..Z a..z 0..9]>/, '_', :g)) ~ '-' ~ (now * 1000000).Int ~ '.raku').Str;
            try { $tmp.IO.spurt(%fr<after>, :enc('utf8')) };
            my $p = try {
                run $*EXECUTABLE.Str, "-I$reku-lib", '-e', VERIFY-DRIVER,
                    $root-io.Str, %fr<file>.Str, $tmp, :out, :err;
            };
            my $perr = $!;
            if !$p.defined || !($p ~~ Proc) {
                %fr<syntax_ok> = False;
                %fr<error> = '验证子进程启动失败：' ~ ($perr.defined ?? $perr.message.Str !! '未知错误');
                $all-ok = False;
                try { $tmp.IO.unlink }
                next;
            }
            my Str $out = $p.out.slurp(:close);
            my Str $err = $p.err.slurp(:close);
            my $j = try { from-json($out) };
            if $j.defined && $j ~~ Hash {
                %fr<syntax_ok> = ?($j<ok> // False);
                %fr<error> = ($j<error> // '').Str;
            }
            else {
                my Str $detail = $err.lines.first(*.chars) // $out.lines.first(*.chars) // '未知错误';
                %fr<syntax_ok> = False;
                %fr<error> = "验证子进程失败：{$detail}";
            }
            $all-ok = False unless %fr<syntax_ok>;
            try { $tmp.IO.unlink }
        }
    }

    %(
        schema => 'rakuast-json-1',
        ok => ?$all-ok,
        kind => 'lazy',
        root => $root-io.Str,
        files => @($scan<files>).elems,
        auto_candidates => $auto-total,
        review_candidates => $review-total,
        changed => ?(@results.grep({ .<changed> }).elems > 0),
        results => @results.List,
    );
}
