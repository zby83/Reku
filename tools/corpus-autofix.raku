#!/usr/bin/env raku
# =============================================================================
# corpus-autofix —— 自动修复/迁移全语料零误伤回归（dry-run + 内存应用 + 验证闭环）。
#
# 每个语料分两步取诊断（CLI 内部按文件子进程隔离，不写盘）：
#   1. reku lint <dir> --json     收集 lint 诊断
#   2. reku migrate <dir> --check --json  收集 6.e 迁移 findings
# 然后对命中项逐文件起干净子进程在内存中应用并验证（不写盘）：
#   - fix：Reku::Fix::fix-file(:safe-only / :unsafe)（syntax/no-new-findings/
#          targeted-fixed/idempotent/skipped 闭环）
#   - migrate：Reku::Migrate::migrate-source（syntax/idempotent/迁移后可解析）
# 默认只审计 safe 自动改写；--include-review 同时审计 review 级（fix prefer-bind/
# 条件 unused-use 与 migrate io-multipath-unlink）。任一项验证失败 → exit 1。
# =============================================================================
use lib $?FILE.IO.parent.parent.add('lib');
use JSON::Fast;
use Reku::Fix;
use Reku::Migrate;

my $DRIVER-FIX = q:to/DRIVER/;
use JSON::Fast;
use Reku::Fix;
my ($path, $rel, $root, $ffile, $mode) = @*ARGS;
my $*PROGRAM = $path.IO;
my %out = %( file => $rel, ok => False, triggered => True, changed => False,
             edits => 0, rules => %(), verification_ok => False,
             idempotent => False, syntax_ok => False, skipped => 0, error => '' );
my $text = try { $path.IO.slurp(:enc('utf8')) };
if !$text.defined { %out<error> = '读取失败'; say '@@FIX@@' ~ to-json(%out, :!pretty); exit 0; }
my $findings = try { from-json($ffile.IO.slurp(:enc('utf8'))) };
if !$findings.defined || $findings !~~ Positional {
    %out<error> = 'findings 读取失败'; say '@@FIX@@' ~ to-json(%out, :!pretty); exit 0;
}
my $fr;
{
    my $r = try {
        Reku::Fix::fix-file($text, @$findings, :name($rel), :$root,
            :safe-only($mode eq 'safe'), :unsafe($mode eq 'all'))
    };
    my $err = $!;
    $fr = $r;
    %out<error> = $err.message.Str if $err.defined;
}
if $fr.defined {
    my $v = $fr<verification> // %();
    my %rules;
    for @($fr<edits> // ()) -> $e { %rules{($e<rule> // '').Str}++ }
    %out<ok> = ?($fr<ok> // False);
    %out<changed> = ?($fr<changed> // False);
    %out<edits> = @($fr<edits> // ()).elems;
    %out<rules> = %rules;
    %out<verification_ok> = ?($v<ok> // False);
    %out<idempotent> = ?($v<idempotent> // False);
    %out<targeted_fixed> = ?($v<targeted_fixed> // False);
    %out<no_new_findings> = ?($v<no_new_findings> // False);
    %out<syntax_ok> = ?($fr<syntax_ok> // False);
    %out<skipped> = @($fr<skipped> // ()).elems;
    my Str $fe = ($fr<error> // '').Str;
    my Str $ve = ($v<error> // '').Str;
    %out<error> = $fe.chars ?? $fe !! $ve;
}
say '@@FIX@@' ~ to-json(%out, :!pretty);
DRIVER

my $DRIVER-MIG = q:to/DRIVER/;
use JSON::Fast;
use Reku::Migrate;
use Reku::Parse;
my ($path, $rel, $root, $mode) = @*ARGS;
my $*PROGRAM = $path.IO;
my %out = %( file => $rel, ok => False, triggered => True, changed => False,
             applied => 0, syntax_ok => False, idempotent => False,
             parse_after_ok => False, error => '' );
my $text = try { $path.IO.slurp(:enc('utf8')) };
if !$text.defined { %out<error> = '读取失败'; say '@@MIG@@' ~ to-json(%out, :!pretty); exit 0; }
my $ms;
{
    my $r = try {
        Reku::Migrate::migrate-source($text, :name($rel), :target('6.e'),
            :safe-only($mode eq 'safe'), :unsafe($mode eq 'all'))
    };
    my $err = $!;
    $ms = $r;
    %out<error> = $err.message.Str if $err.defined;
}
if !$ms.defined {
    say '@@MIG@@' ~ to-json(%out, :!pretty);
    exit 0;
}
my Bool $ok = ?($ms<ok> // False);
my Bool $syn = ?($ms<syntax_ok> // False);
%out<ok> = $ok;
%out<changed> = ?($ms<changed> // False);
%out<applied> = ($ms<applied> // 0).Int;
%out<syntax_ok> = $syn;
%out<error> = ($ms<error> // '').Str;
if $ok && %out<changed> {
    my Str $after = ($ms<after> // $text).Str;
    my $again = try {
        Reku::Migrate::migrate-source($after, :name($rel), :target('6.e'),
            :safe-only($mode eq 'safe'), :unsafe($mode eq 'all'))
    };
    my Bool $idem = $again.defined && (($again<applied> // 0) == 0)
                 && !($again<changed> // False);
    my $parsed = try { Reku::Parse::parse($after, :name($rel)) };
    my Bool $pa = ?$parsed.defined;
    %out<idempotent> = $idem;
    %out<parse_after_ok> = $pa;
    %out<ok> = $ok && $syn && $idem && $pa;
    unless %out<ok> {
        my Str $why = !$syn ?? 'migrate 后语法失败'
            !! !$idem ?? 'migrate 不幂等'
            !! !$pa ?? 'migrate 后解析失败' !! '';
        %out<error> = %out<error>.chars ?? %out<error> !! $why;
    }
}
else {
    %out<idempotent> = $ok;
    %out<parse_after_ok> = $ok;
}
say '@@MIG@@' ~ to-json(%out, :!pretty);
DRIVER

my Str $corpus-arg = 'reku,raku-pm,duckula';
my Str $roots-arg = '';
my Int $jobs = 8;
my Str $home = '';
my Str $forgiving = '';
my Str $json = '';
my Bool $include-review = False;
my @argv = @*ARGS;
my Int $ai = 0;
while $ai < @argv.elems {
    my Str $a = @argv[$ai];
    given $a {
        when /^ '--corpus=' (.+) $/ { $corpus-arg = ~$0 }
        when /^ '--roots=' (.+) $/ { $roots-arg = ~$0 }
        when /^ '--jobs=' (\d+) $/ { $jobs = max(1, +$0) }
        when /^ '--home=' (.+) $/ { $home = ~$0 }
        when /^ '--forgiving=' (.+) $/ { $forgiving = ~$0 }
        when /^ '--json=' (.+) $/ { $json = ~$0 }
        when '--include-review' { $include-review = True }
        when '--help' | '-h' {
            say '用法：raku tools/corpus-autofix.raku [--corpus=reku,raku-pm,duckula] [--roots=name=path,...] [--jobs=N] [--forgiving=FILE] [--include-review] [--json=FILE]';
            exit 0;
        }
        default { die "未知参数：$a" }
    }
    $ai++;
}

my $repo = $?FILE.IO.parent.parent;
my Str $raku = $*EXECUTABLE.Str;
my Str $cli = $repo.add('bin/reku.raku').Str;
my Str $mode = $include-review ?? 'all' !! 'safe';

my $base = $home.chars ?? $home.IO !! $repo.parent;
my %all = (
    'reku'    => $repo,
    'raku-pm' => $base.add('raku-pm'),
    'duckula' => $base.add('duckula'),
    'rakuish' => $base.add('rakuish'),
);
for $roots-arg.split(',').map(*.trim).grep(*.chars) -> $spec {
    my ($n, $p) = $spec.split('=', 2);
    die "--roots 格式应为 name=path：$spec" unless $n.defined && $p.defined && $n.chars && $p.chars;
    %all{$n.trim} = $p.trim.IO.absolute.IO;
}
my @names = $corpus-arg.split(',').map(*.trim).grep(*.chars);

my @forgive;
if $forgiving.chars {
    my $ff = $forgiving.IO;
    die "forgiving 文件不存在：$forgiving" unless $ff.e && $ff.f;
    for $ff.lines -> $line {
        my Str $x = $line.trim;
        next unless $x.chars && !$x.starts-with('#');
        @forgive.push($x.subst('\\', '/', :g));
    }
}
my sub is-forgiven(Str:D $rel --> Bool:D) {
    return False unless @forgive.elems;
    my Str $n = $rel.subst('\\', '/', :g);
    for @forgive -> $pat {
        return True if $n eq $pat || $n.ends-with('/' ~ $pat) || $n.ends-with($pat);
    }
    False;
}

my $work = $*TMPDIR.add("reku-autofix-{$*PID}-" ~ now.floor);
$work.mkdir(:parents);
END { try { } } # 临时 findings 文件随系统清理；输出不依赖工作目录
my Int $seq = 0;

my sub run-cli-json(Str:D $corpus-name, Str:D $kind, *@args --> Hash) {
    my $proc = run $raku, '-I' ~ $repo.add('lib').Str, $cli, |@args, :out, :err, :enc<utf8-c8>;
    my Str $out = $proc.out.slurp(:close);
    my Str $err = $proc.err.slurp(:close);
    my $doc = try { from-json($out) };
    if !$doc.defined || $doc !~~ Hash {
        my Str $detail = $err.lines.grep(*.chars).head(2).join(' | ');
        return %( ok => False, doc => Hash, error => "reku {$kind} 输出解析失败（exit {$proc.exitcode}）"
            ~ ($detail.chars ?? "：$detail" !! '') );
    }
    %( ok => True, doc => $doc, error => '' );
}

my sub run-wave(@tasks --> List) {
    my @done;
    for @tasks.batch($jobs) -> @wave {
        my @running;
        for @wave -> %t {
            my @cmd;
            if %t<kind> eq 'fix' {
                my Str $ff = $work.add("findings-{++$seq}.json").Str;
                $ff.IO.spurt(to-json(@(%t<findings>), :!pretty), :enc('utf8'));
                @cmd = $raku, '-I' ~ $repo.add('lib').Str, |@(%t<pre>),
                    '-e', $DRIVER-FIX,
                    %t<file>.absolute.Str, %t<rel>, %t<root>, $ff, $mode;
                %t<ff> = $ff;
            }
            else {
                @cmd = $raku, '-I' ~ $repo.add('lib').Str, |@(%t<pre>),
                    '-e', $DRIVER-MIG,
                    %t<file>.absolute.Str, %t<rel>, %t<root>, $mode;
            }
            my $proc = Proc::Async.new(@cmd[0], |@cmd[1 .. *-1], :out, :err, :enc<utf8-c8>);
            my @out;
            my @err;
            $proc.stdout.tap(-> $c { @out.push($c) });
            $proc.stderr.tap(-> $c { @err.push($c) });
            @running.push: %( promise => $proc.start, out => @out, err => @err, |%t );
        }
        for @running -> $j {
            my $p = try { await $j<promise> };
            my Str $out = $j<out>.join;
            my Str $err = $j<err>.join;
            my Str $marker = $j<kind> eq 'fix' ?? '@@FIX@@' !! '@@MIG@@';
            my $rec;
            for $out.lines.grep(*.starts-with($marker)) -> $line {
                my $parsed = try { from-json($line.substr($marker.chars)) };
                $rec = $parsed if $parsed ~~ Hash;
            }
            if !$rec.defined {
                my Str $detail = $err.lines.grep(*.chars).head(3).join(' | ');
                $rec = %(
                    file => $j<rel>, ok => False, triggered => True,
                    error => $detail.chars ?? "子进程无有效输出：$detail" !! '子进程无有效输出',
                );
            }
            $rec<kind> = $j<kind>;
            @done.push($rec);
        }
    }
    @done.List;
}

my Bool $global-ok = True;
my %report;
my %totals = %(
    files => 0, parsed => 0, parse_errors => 0, known_fail => 0,
    fix_triggered => 0, fix_changed => 0, fix_edits => 0, fix_failed => 0,
    migrate_triggered => 0, migrate_changed => 0, migrate_applied => 0,
    migrate_failed => 0, lint_findings => 0, migrate_findings => 0, crashes => 0,
);

for @names -> $name {
    my $dir := %all{$name} // die "未知语料：$name（可用 --roots=name=path 指定）";
    die "语料目录不存在：$dir" unless $dir.e && $dir.d;
    say "==> $name（{$dir}）";

    my %lint-run = run-cli-json($name, 'lint', 'lint', $dir.Str, '--json', '--jobs=' ~ $jobs);
    my %mig-run = run-cli-json($name, 'migrate', 'migrate', $dir.Str,
        '--target=6.e', '--check', '--json', '--jobs=' ~ $jobs);

    my @cli-failures;
    @cli-failures.push("lint：{%lint-run<error>}") unless %lint-run<ok>;
    @cli-failures.push("migrate：{%mig-run<error>}") unless %mig-run<ok>;

    my $ldoc = %lint-run<ok> ?? %lint-run<doc> !! Hash;
    my $mdoc = %mig-run<ok> ?? %mig-run<doc> !! Hash;
    my @lint-findings = @($ldoc<findings> // ());
    my @mig-findings = @($mdoc<findings> // ());
    my @mig-results = @($mdoc<results> // ());
    my Int $file-count = ($ldoc<files> // 0).Int;

    # Windows .precomp 锁竞争临时失败：对受影响的少量文件串行重试（--jobs=1）。
    my @ltrans = @lint-findings.grep({
        (.<rule> // '') eq 'parse-error'
        && (.<msg> // '').Str ~~ /'Permission denied' | 'repo-id' | 'Failed to open file'/
    });
    if @ltrans.elems && %lint-run<ok> {
        my @rels = @ltrans.map({ (.<file> // '').Str }).unique.List;
        my %retry = run-cli-json($name, 'lint', 'lint', $dir.Str, '--json',
            '--jobs=1', '--paths=' ~ @rels.join(','));
        if %retry<ok> {
            my %rset = @rels.map({ $_ => True });
            my $rdoc = %retry<doc>;
            @lint-findings = @lint-findings.grep({ !%rset{($_<file> // '').Str} }).List;
            for @($rdoc<findings> // ()) -> $f {
                @lint-findings.push($f) if %rset{($f<file> // '').Str};
            }
        }
    }
    my @mtrans;
    for @mig-results -> $r {
        next if ($r<ok> // True);
        if (($r<error> // '').Str ~~ /'Permission denied' | 'repo-id' | 'Failed to open file'/) {
            @mtrans.push((($r<source> // '').Str.subst('\\', '/', :g)));
        }
    }
    if @mtrans.elems {
        for @mtrans.unique -> $rel {
            my $abs = $dir.add($rel);
            next unless $abs.e;
            my %rr = run-cli-json($name, 'migrate', 'migrate', $abs.Str,
                '--target=6.e', '--check', '--json', '--jobs=1');
            next unless %rr<ok>;
            my $rdoc = %rr<doc>;
            my $r0 = @($rdoc<results> // ())[0];
            next unless $r0.defined && ($r0<ok> // False);
            my %nr = %$r0;
            %nr<source> = $rel;
            @mig-results = @mig-results.grep({ ((.<source> // '').Str.subst('\\', '/', :g)) ne $rel }).List;
            @mig-results.push(%nr);
            @mig-findings = @mig-findings.grep({ ((.<file> // '').Str.subst('\\', '/', :g)) ne $rel }).List;
            for @($rdoc<findings> // ()) -> $f {
                my %x = %$f;
                %x<file> = $rel;
                @mig-findings.push(%x);
            }
        }
    }

    my sub ignored-temp(Str:D $rel --> Bool:D) {
        my Str $n = $rel.subst('\\', '/', :g);
        $n.starts-with('tmp-') || $n.contains('/tmp-');
    }
    my %temp-files;
    my %lint-rules;
    my %parse-files;
    my %lint-by-file;
    for @lint-findings -> $f {
        my Str $rel = ($f<file> // '').Str.subst('\\', '/', :g);
        if $rel.chars && ignored-temp($rel) {
            %temp-files{$rel} = True;
            next;
        }
        my Str $r = ($f<rule> // '').Str;
        %lint-rules{$r}++;
        next unless $rel.chars;
        if $r eq 'parse-error' {
            %parse-files{$rel} //= ($f<msg> // 'parse-error').Str;
        }
        else {
            %lint-by-file{$rel}.push($f);
        }
    }
    my %mig-recipes;
    my %mig-safety;
    my %mig-by-file;
    for @mig-findings -> $f {
        my Str $rel = ($f<file> // '').Str.subst('\\', '/', :g);
        next if $rel.chars && ignored-temp($rel);
        %mig-recipes{($f<recipe> // '').Str}++;
        %mig-safety{($f<safety> // '').Str}++;
        next unless $rel.chars;
        %mig-by-file{$rel}.push($f);
    }
    for @mig-results -> $r {
        next if ($r<ok> // True);
        my Str $rel = ($r<source> // '').Str.subst('\\', '/', :g);
        if $rel.chars && ignored-temp($rel) {
            %temp-files{$rel} = True;
            next;
        }
        %parse-files{$rel} //= ($r<error> // 'migrate parse 失败').Str if $rel.chars;
    }
    $file-count = max(0, $file-count - %temp-files.elems);

    my @pre = ();
    my $lib = $dir.add('lib');
    @pre.push('-I' ~ $lib.absolute.Str) if $lib.d;

    my @tasks;
    my %fix-candidate = $include-review
        ?? <bind-then-write unused-use prefer-bind perl-to-raku perl-var-to-raku>.map({ $_ => True })
        !! <bind-then-write unused-use perl-to-raku perl-var-to-raku>.map({ $_ => True });
    for %lint-by-file.kv -> $rel, @fs {
        next if %parse-files{$rel}:exists;
        my @pick = @fs.grep({ %fix-candidate{($_<rule> // '').Str}:exists });
        next unless @pick.elems;
        my $abs = $dir.add($rel);
        next unless $abs.e;
        @tasks.push: %(
            kind => 'fix', file => $abs, rel => $rel, root => $dir.absolute.Str,
            findings => @fs.List, pre => @pre,
        );
    }
    for %mig-by-file.kv -> $rel, @fs {
        next if %parse-files{$rel}:exists;
        my @action = @fs.grep(-> $f {
            my Str $s = ($f<safety> // '').Str;
            ($f<replacement>:exists) && ($s eq 'safe' || ($include-review && $s eq 'review'))
        });
        next unless @action.elems;
        my $abs = $dir.add($rel);
        next unless $abs.e;
        @tasks.push: %(
            kind => 'migrate', file => $abs, rel => $rel, root => $dir.absolute.Str,
            pre => @pre,
        );
    }

    my @results = run-wave(@tasks);

    my @known-fail-files;
    my @unexpected-parse;
    for %parse-files.kv -> $rel, $msg {
        if is-forgiven($rel) { @known-fail-files.push($rel) }
        else { @unexpected-parse.push($rel) }
    }
    my @fix-failures;
    my @mig-failures;
    my @crashes;
    my %fix-rules-seen;
    my Int $fix-trig = 0;
    my Int $fix-changed = 0;
    my Int $fix-edits = 0;
    my Int $mig-trig = 0;
    my Int $mig-changed = 0;
    my Int $mig-applied = 0;
    for @results -> %r {
        if %r<kind> eq 'fix' {
            $fix-trig++;
            $fix-changed++ if %r<changed>;
            $fix-edits += (%r<edits> // 0).Int;
            for %(%r<rules> // %()).kv -> $k, $v {
                %fix-rules-seen{$k} = (%fix-rules-seen{$k} // 0) + $v.Int;
            }
            unless (%r<ok> // False) && (%r<verification_ok> // False) {
                my Str $rel = (%r<file> // '').Str;
                if is-forgiven($rel) {
                    @known-fail-files.push($rel)
                        unless @known-fail-files.first({ $_ eq $rel }).defined;
                }
                else {
                    @fix-failures.push: %(
                        file => $rel,
                        error => (%r<error> // '').Str,
                        verification => %(
                            ok => ?(%r<verification_ok> // False),
                            syntax_ok => ?(%r<syntax_ok> // False),
                            idempotent => ?(%r<idempotent> // False),
                            targeted_fixed => ?(%r<targeted_fixed> // False),
                            no_new_findings => ?(%r<no_new_findings> // False),
                            skipped => (%r<skipped> // 0).Int,
                        ),
                    );
                }
            }
        }
        elsif %r<kind> eq 'migrate' {
            $mig-trig++;
            $mig-changed++ if %r<changed>;
            $mig-applied += (%r<applied> // 0).Int;
            unless %r<ok> {
                my Str $rel = (%r<file> // '').Str;
                if is-forgiven($rel) {
                    @known-fail-files.push($rel)
                        unless @known-fail-files.first({ $_ eq $rel }).defined;
                }
                else {
                    @mig-failures.push: %(
                        file => $rel,
                        error => (%r<error> // '').Str,
                        syntax_ok => ?(%r<syntax_ok> // False),
                        idempotent => ?(%r<idempotent> // False),
                        parse_after_ok => ?(%r<parse_after_ok> // False),
                    );
                }
            }
        }
        else {
            @crashes.push: %( file => %r<file> // '', error => %r<error> // '' );
        }
    }

    my @parse-list;
    for %parse-files.kv -> $k, $v { @parse-list.push: %( file => $k, error => $v ) }
    my %c = %(
        files => $file-count,
        parsed => max(0, $file-count - %parse-files.elems),
        parse_errors => %parse-files.elems,
        known_fail => @known-fail-files.elems,
        unexpected_parse => @unexpected-parse.elems,
        crashes => @crashes.elems,
        cli_failures => @cli-failures.List,
        lint_findings => @lint-findings.elems,
        lint_rules => %lint-rules,
        fix => %(
            mode => $mode,
            triggered_files => $fix-trig,
            changed_files => $fix-changed,
            edits => $fix-edits,
            applied_rules => %fix-rules-seen,
            failed_files => @fix-failures.elems,
            failures => @fix-failures.List,
        ),
        migrate => %(
            mode => $mode,
            findings => @mig-findings.elems,
            recipes => %mig-recipes,
            safety => %mig-safety,
            triggered_files => $mig-trig,
            changed_files => $mig-changed,
            applied => $mig-applied,
            failed_files => @mig-failures.elems,
            failures => @mig-failures.List,
        ),
        parse_error_files => @parse-list.List,
        known_fail_files => @known-fail-files.sort.List,
        unexpected_parse_files => @unexpected-parse.sort.List,
        ok => (@cli-failures.elems == 0 && @unexpected-parse.elems == 0
               && @fix-failures.elems == 0 && @mig-failures.elems == 0
               && @crashes.elems == 0) ?? True !! False,
    );
    %report{$name} = %c;
    %totals<files> += %c<files>;
    %totals<parsed> += %c<parsed>;
    %totals<parse_errors> += %c<parse_errors>;
    %totals<known_fail> += %c<known_fail>;
    %totals<lint_findings> += %c<lint_findings>;
    %totals<migrate_findings> += %c<migrate><findings>;
    %totals<fix_triggered> += $fix-trig;
    %totals<fix_changed> += $fix-changed;
    %totals<fix_edits> += $fix-edits;
    %totals<fix_failed> += @fix-failures.elems;
    %totals<migrate_triggered> += $mig-trig;
    %totals<migrate_changed> += $mig-changed;
    %totals<migrate_applied> += $mig-applied;
    %totals<migrate_failed> += @mig-failures.elems;
    %totals<crashes> += @crashes.elems;
    $global-ok = False unless %c<ok>;

    say "    files={%c<files>} parsed={%c<parsed>} parse_errors={%c<parse_errors>} known_fail={%c<known_fail>} lint_findings={%c<lint_findings>} migrate_findings={%c<migrate><findings>}";
    say "    fix({$mode}): triggered={$fix-trig} changed={$fix-changed} edits={$fix-edits} failed={@fix-failures.elems}";
    say "    migrate({$mode}): triggered={$mig-trig} changed={$mig-changed} applied={$mig-applied} failed={@mig-failures.elems}";
    for @cli-failures -> $m { say "    !! CLI：$m" }
    for @crashes -> $e { say "    !! crash {$e<file>}: {$e<error>}" }
    for @fix-failures -> $e { say "    !! fix fail {$e<file>}: {$e<error>}" }
    for @mig-failures -> $e { say "    !! migrate fail {$e<file>}: {$e<error>}" }
    for @unexpected-parse -> $f { say "    !! parse fail：$f" }
    $*OUT.flush;
}

my $commit = (try { run('git', '-C', $repo.Str, 'rev-parse', '--short', 'HEAD',
                       :out).out.slurp(:close).trim } // 'unknown');
my Str $stamp = DateTime.now.Str;
my %doc = %(
    schema    => 'reku-corpus-autofix-1',
    kind      => 'corpus-autofix',
    ok        => ?$global-ok,
    mode      => $mode,
    include_review => ?$include-review,
    commit    => $commit,
    generated => $stamp,
    corpora   => %report,
    totals    => %totals,
    fix_rules => Reku::Fix::fix-rules().map(*<id>).List,
    migrate_recipes => Reku::Migrate::recipes().map(*<id>).List,
);
say '';
my Str $verdict = $global-ok
    ?? "✓ 通过（{$mode} 模式 fix/migrate 全语料 dry-run 零误伤，验证闭环全部通过）"
    !! "✗ 存在验证失败/未归类解析失败（{$mode} 模式）";
say "==> 结论：{$verdict}（HEAD $commit）";
say "    totals：files={%totals<files>} parsed={%totals<parsed>} fix_triggered={%totals<fix_triggered>} fix_edits={%totals<fix_edits>} migrate_triggered={%totals<migrate_triggered>} migrate_applied={%totals<migrate_applied>} fix_failed={%totals<fix_failed>} migrate_failed={%totals<migrate_failed>} crashes={%totals<crashes>}";
if $json.chars {
    my $path = $json.IO;
    $path.parent.mkdir(:parents) unless $path.parent.e;
    $path.spurt(to-json(%doc, :sorted-keys, :pretty(True)) ~ "\n", :enc('utf8'));
    say "==> 报告已写入：$path";
}
exit $global-ok ?? 0 !! 1;
