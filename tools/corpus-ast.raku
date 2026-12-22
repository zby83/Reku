#!/usr/bin/env raku
# =============================================================================
# corpus-ast —— AST 工具链全语料回归（dump + query + compare 自反 + roundtrip）。
#
# 对 Reku / raku-pm / Duckula（或 --roots 指定的自定义语料）逐文件跑：
#   1. Reku::Parse::parse 解析（失败计入 parse_errors）
#   2. serialize 生成 rakuast-json-1 文档
#   3. Query::query($doc, '*') 计数应等于节点总数
#   4. Diff::diff-docs($doc, $doc) 自反应 equal
#   5. Diff::roundtrip-source(.AST → .DEPARSE → .AST) 结构往返
# 每文件一个子进程（RakuAST 同进程多文件会污染符号表）；波次并行。
#
# 用法：
#   raku tools/corpus-ast.raku
#   raku tools/corpus-ast.raku --corpus=reku,duckula
#   raku tools/corpus-ast.raku --jobs=12 --forgiving=tools/corpus-ast-known-fail.txt
#   raku tools/corpus-ast.raku --json=tools/corpus-ast/latest.json
#   raku tools/corpus-ast.raku --roots="fixture=C:\tmp\corpus"
# =============================================================================
use lib $?FILE.IO.parent.parent.add('lib');
use JSON::Fast;
use Reku::SourceFiles;

my $DRIVER = q:to/DRIVER/;
use JSON::Fast;
use Reku::Parse;
use Reku::AST::Serialize;
use Reku::AST::Query;
use Reku::AST::Diff;

my Str $path = @*ARGS[0];
my Str $name = @*ARGS[1];
my $f = $path.IO;
my $*PROGRAM = $f;
my %out = %( file => $name, ok => False, stage => 'read' );
my $text = try { $f.slurp(:enc('utf8')) };
if !$text.defined {
    %out<error> = '读取失败';
    say '@@AST@@' ~ to-json(%out, :!pretty);
    exit 0;
}
my $parsed = try { Reku::Parse::parse($text, :name($f.Str)) };
my $perr = $!;
if !$parsed.defined {
    my Str $msg = $perr.defined ?? $perr.message.Str !! '解析失败';
    %out<stage> = 'parse';
    %out<error> = $msg.subst(/\s+/, ' ', :g);
    %out<error> = %out<error>.substr(0, 400) if %out<error>.chars > 400;
    say '@@AST@@' ~ to-json(%out, :!pretty);
    exit 0;
}
{
    my Bool $driver-ok = False;
    {
        my $r = try {
            my $doc = Reku::AST::Serialize::serialize($parsed);
            my @nodes = @($doc<nodes>);
            %out<nodes> = @nodes.elems;
            my $q = Reku::AST::Query::query($doc, '*');
            %out<query_count> = @$q.elems;
            %out<query_ok> = (@$q.elems == @nodes.elems) ?? True !! False;
            my $self = Reku::AST::Diff::diff-docs($doc, $doc);
            %out<compare_ok> = ?$self<equal>;
            my $rt = Reku::AST::Diff::roundtrip-source($parsed);
            %out<roundtrip_ok> = ?($rt<ok> // False);
            %out<roundtrip_stage> = ($rt<stage> // 'unknown').Str;
            my Str $rterr = ($rt<error> // '').Str.subst(/\s+/, ' ', :g);
            %out<roundtrip_error> = $rterr.chars > 400 ?? $rterr.substr(0, 400) !! $rterr;
            if !%out<roundtrip_ok> && ($rt<stage> // '') eq 'diff' {
                my %dt;
                my $rd = $rt<diff> // %();
                for <added removed> -> $k {
                    for @($rd{$k} // ()) -> $e {
                        %dt{"{$k}:" ~ ($e<type> // '?')}++;
                    }
                }
                for @($rd<changed> // ()) -> $e {
                    %dt{"changed:" ~ ($e<type> // '?')}++;
                }
                %out<diff_types> = %dt;
            }
            True;
        };
        $driver-ok = ?$r;
    }
    if !$driver-ok {
        my $err = $!;
        %out<stage> = 'driver';
        %out<error> = ($err.defined ?? $err.message.Str !! 'driver 失败').subst(/\s+/, ' ', :g);
    }
    elsif %out<roundtrip_ok> {
        %out<ok> = True;
        %out<stage> = 'ok';
    }
    else {
        %out<stage> = 'roundtrip';
        %out<error> = %out<roundtrip_error> // 'roundtrip 不一致';
    }
}
say '@@AST@@' ~ to-json(%out, :!pretty);
DRIVER

sub MAIN(
    Str :$corpus = 'reku,raku-pm,duckula',
    Str :$roots = '',
    Int :$jobs = 8,
    Str :$home = '',
    Str :$forgiving = '',
    Str :$json = ''
) {
    my $repo = $?FILE.IO.parent.parent;
    my $base = $home.chars ?? $home.IO !! $repo.parent;
    my %all = (
        'reku'    => $repo,
        'raku-pm' => $base.add('raku-pm'),
        'duckula' => $base.add('duckula'),
    );
    for $roots.split(',').map(*.trim).grep(*.chars) -> $spec {
        my ($n, $p) = $spec.split('=', 2);
        die "--roots 格式应为 name=path：$spec" unless $n.defined && $p.defined && $n.chars && $p.chars;
        %all{$n.trim} = $p.trim.IO.absolute.IO;
    }
    my @names = $corpus.split(',').map(*.trim).grep(*.chars);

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

    my Str $exec = $*EXECUTABLE.Str;
    my Int $done = 0;
    my sub decode-rec(Str:D $out --> Hash) {
        for $out.lines.grep(*.starts-with('@@AST@@')) -> $line {
            my $parsed = try { from-json($line.substr(7)) };
            return $parsed if $parsed ~~ Hash;
        }
        Hash;
    }
    my Bool $global-ok = True;
    my %report;
    my %totals = %(
        files => 0, parsed => 0, parse_errors => 0, roundtrip_ok => 0,
        roundtrip_failed => 0, compare_failed => 0, query_failed => 0,
        known_fail => 0, unexpected_fail => 0, crashes => 0,
    );

    for @names -> $name {
        my $dir := %all{$name} // die "未知语料：$name（可用 --roots=name=path 指定）";
        die "语料目录不存在：$dir" unless $dir.e && $dir.d;
        my @files = Reku::SourceFiles.new.discover($dir).List;
        say "==> $name（{$dir}，{@files.elems} 文件）";

        my @pre = '-I' ~ $repo.add('lib').Str;
        my $lib = $dir.add('lib');
        @pre.push('-I' ~ $lib.Str) if $lib.d;

        my @tasks = @files.map(-> $f {
            my Str $rel = (($f.relative($dir) // $f.basename).Str.subst('\\', '/', :g));
            %( file => $f, rel => $rel );
        });

        my @records;
        for @tasks.batch($jobs) -> @wave {
            my @running;
            for @wave -> $t {
                my $proc = Proc::Async.new($exec, |@pre, '-e', $DRIVER,
                    $t<file>.absolute.Str, $t<rel>, :enc<utf8-c8>);
                my @out;
                my @err;
                $proc.stdout.tap(-> $c { @out.push($c) });
                $proc.stderr.tap(-> $c { @err.push($c) });
                @running.push: %( promise => $proc.start, out => @out, err => @err, :$t );
            }
            for @running -> $j {
                my $p = try { await $j<promise> };
                my Str $out = $j<out>.join;
                my $rec = decode-rec($out);
                my Str $detail = $j<err>.join.lines.grep(*.chars).head(3).join(' | ');
                if !$rec.defined && $detail ~~ /'Permission denied' | 'repo-id' | 'Failed to open file'/ {
                    # Windows .precomp 锁竞争：串行重试最多 2 次
                    for 1 .. 2 {
                        sleep 0.5;
                        my $proc = Proc::Async.new($exec, |@pre, '-e', $DRIVER,
                            $j<t><file>.absolute.Str, $j<t><rel>, :enc<utf8-c8>);
                        my @rout;
                        my @rerr;
                        $proc.stdout.tap(-> $c { @rout.push($c) });
                        $proc.stderr.tap(-> $c { @rerr.push($c) });
                        await $proc.start;
                        $rec = decode-rec(@rout.join);
                        last if $rec.defined;
                        $detail = @rerr.join.lines.grep(*.chars).head(3).join(' | ');
                    }
                }
                if !$rec.defined {
                    $rec = %(
                        file => $j<t><rel>, ok => False, stage => 'crash',
                        error => $detail.chars ?? "子进程无有效输出：$detail" !! '子进程无有效输出',
                    );
                }
                @records.push($rec);
                $done++;
                if $done % 25 == 0 {
                    note "  ... 已处理 $done 文件";
                }
            }
        }
        @records = @records.sort({ .<file> });

        my @parse-errors;
        my @roundtrip-failures;
        my @compare-failures;
        my @query-failures;
        my @crashes;
        my @unexpected;
        my @known-fail-files;
        my Int $parsed-n = 0;
        my Int $rt-ok = 0;
        for @records -> %r {
            my Str $rel = %r<file>;
            my Bool $forgiven = is-forgiven($rel);
            if %r<stage> eq 'parse' || %r<stage> eq 'read' {
                @parse-errors.push: %( file => $rel, error => %r<error> // '' );
                if $forgiven { @known-fail-files.push($rel) }
                else { @unexpected.push($rel) }
                next;
            }
            if %r<stage> eq 'crash' || %r<stage> eq 'driver' {
                @crashes.push: %( file => $rel, error => %r<error> // '' );
                @unexpected.push($rel);
                next;
            }
            $parsed-n++;
            my Bool $bad = False;
            if %r<roundtrip_ok> {
                $rt-ok++;
            }
            else {
                $bad = True;
                my %rf = %(
                    file => $rel,
                    stage => %r<roundtrip_stage> // 'unknown',
                    error => %r<roundtrip_error> // (%r<error> // ''),
                );
                %rf<diff_types> = %r<diff_types> if (%r<diff_types> // Any).defined;
                @roundtrip-failures.push: %rf;
            }
            unless %r<compare_ok> {
                $bad = True;
                @compare-failures.push: %( file => $rel );
            }
            unless %r<query_ok> {
                $bad = True;
                @query-failures.push: %( file => $rel, nodes => %r<nodes> // 0, query_count => %r<query_count> // 0 );
            }
            if $bad {
                if $forgiven { @known-fail-files.push($rel) }
                else { @unexpected.push($rel) }
            }
        }

        my %c = %(
            files => @files.elems,
            parsed => $parsed-n,
            parse_errors => @parse-errors.elems,
            roundtrip_ok => $rt-ok,
            roundtrip_failed => @roundtrip-failures.elems,
            compare_failed => @compare-failures.elems,
            query_failed => @query-failures.elems,
            known_fail => @known-fail-files.elems,
            unexpected_fail => @unexpected.elems,
            crashes => @crashes.elems,
            ok => (@unexpected.elems == 0 && @crashes.elems == 0) ?? True !! False,
            parse_error_files => @parse-errors.List,
            roundtrip_failures => @roundtrip-failures.List,
            compare_failures => @compare-failures.List,
            query_failures => @query-failures.List,
            crash_files => @crashes.List,
            known_fail_files => @known-fail-files.sort.List,
            unexpected_fail_files => @unexpected.sort.List,
        );
        %report{$name} = %c;
        %totals<files> += %c<files>;
        %totals<parsed> += %c<parsed>;
        %totals<parse_errors> += %c<parse_errors>;
        %totals<roundtrip_ok> += %c<roundtrip_ok>;
        %totals<roundtrip_failed> += %c<roundtrip_failed>;
        %totals<compare_failed> += %c<compare_failed>;
        %totals<query_failed> += %c<query_failed>;
        %totals<known_fail> += %c<known_fail>;
        %totals<unexpected_fail> += %c<unexpected_fail>;
        %totals<crashes> += %c<crashes>;
        $global-ok = False unless %c<ok>;

        say "    files={%c<files>} parsed={%c<parsed>} parse_errors={%c<parse_errors>} roundtrip_ok={%c<roundtrip_ok>}/{%c<parsed>} compare_failed={%c<compare_failed>} query_failed={%c<query_failed>} known_fail={%c<known_fail>} unexpected={%c<unexpected_fail>}";
        for @crashes -> $e { say "    !! crash {$e<file>}: {$e<error>}" }
        for @unexpected -> $f { say "    !! unexpected fail：$f" }
    }

    my $commit = (try { run('git', '-C', $repo.Str, 'rev-parse', '--short', 'HEAD',
                           :out).out.slurp(:close).trim } // 'unknown');
    my Str $stamp = DateTime.now.Str;
    my %doc = %(
        schema    => 'reku-corpus-ast-1',
        kind      => 'corpus-ast',
        ok        => ?$global-ok,
        commit    => $commit,
        generated => $stamp,
        corpora   => %report,
        totals    => %totals,
    );
    say '';
    say "==> 结论：{$global-ok ?? '✓ 通过（dump/query/compare 自反/roundtrip 全部通过，known-fail 已归类）'
                                !! '✗ 存在未归类失败'}（HEAD $commit）";
    say "    totals：files={%totals<files>} parsed={%totals<parsed>} roundtrip_ok={%totals<roundtrip_ok>} known_fail={%totals<known_fail>} unexpected={%totals<unexpected_fail>} crashes={%totals<crashes>}";

    if $json.chars {
        my $path = $json.IO;
        $path.parent.mkdir(:parents) unless $path.parent.e;
        $path.spurt(to-json(%doc, :sorted-keys, :pretty(True)) ~ "\n", :enc('utf8'));
        say "==> 报告已写入：$path";
    }
    exit $global-ok ?? 0 !! 1;
}
