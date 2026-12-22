#!/usr/bin/env raku
# =============================================================================
# ecosystem-scan —— 6.e 生态就绪度聚合扫描（按发行版目录调用 reku migrate）。
#
# 用法：
#   raku tools/ecosystem-scan.raku --root=reku=C:\src\Reku --root=duckula=C:\src\duckula
#   raku tools/ecosystem-scan.raku --list=distros.txt --json=scan.json
#   --list 文件每行 `name=path` 或 `name path`（# 开头为注释）。
#
# 每个发行版（只读，不写盘）运行：
#   reku migrate <dir> --target=6.e --check --json --jobs=N
# 聚合输出 schema=reku-ecosystem-scan-1（kind=ecosystem-scan）：
#   projects[] / totals / by_recipe / by_safety / findings（含 project/file/line/recipe）
# 扫描本身成功但存在 findings 时退出码仍为 0（报告模式）；调用方按
# by_safety.safe / .review 判断阻断。任一发行版调用/解析失败 → exit 1。
# =============================================================================
use JSON::Fast;

my @root-args;
my Str $list = '';
my Str $target = '6.e';
my Int $jobs = 8;
my Str $json = '';
my @argv = @*ARGS;
my Int $ai = 0;
while $ai < @argv.elems {
    my Str $a = @argv[$ai];
    given $a {
        when /^ '--root=' (.+) $/ { @root-args.push(~$0) }
        when '--root' {
            $ai++;
            die '--root 缺少值' unless $ai < @argv.elems;
            @root-args.push(@argv[$ai]);
        }
        when /^ '--list=' (.+) $/ { $list = ~$0 }
        when '--list' {
            $ai++;
            die '--list 缺少值' unless $ai < @argv.elems;
            $list = @argv[$ai];
        }
        when /^ '--target=' (.+) $/ { $target = ~$0 }
        when /^ '--jobs=' (\d+) $/ { $jobs = max(1, +$0) }
        when /^ '--json=' (.+) $/ { $json = ~$0 }
        when '--help' | '-h' {
            say '用法：raku tools/ecosystem-scan.raku --root=name=path [--root=...] [--list=FILE] [--target=6.e] [--jobs=N] [--json=FILE]';
            exit 0;
        }
        default { die "未知参数：$a" }
    }
    $ai++;
}
{
    my @specs;
    for @root-args -> $s {
        my ($n, $p) = $s.split('=', 2);
        die "--root 格式应为 name=path：$s" unless $n.defined && $p.defined && $n.chars && $p.chars;
        @specs.push: %( name => $n.trim, path => $p.trim );
    }
    if $list.chars {
        my $lf = $list.IO;
        die "list 文件不存在：$list" unless $lf.e && $lf.f;
        for $lf.lines -> $line {
            my Str $x = $line.trim;
            next unless $x.chars && !$x.starts-with('#');
            my ($n, $p) = $x.contains('=') ?? $x.split('=', 2) !! $x.split(/\s+/, 2);
            die "--list 行格式应为 name=path 或 name path：$line" unless $n.defined && $p.defined;
            @specs.push: %( name => $n.trim, path => $p.trim );
        }
    }
    die '需要至少一个 --root=name=path 或 --list=FILE' unless @specs.elems;

    my $repo = $?FILE.IO.parent.parent;
    my $cli = $repo.add('bin/reku.raku').Str;
    my $raku = $*EXECUTABLE.Str;

    my @projects;
    my %by-recipe;
    my %by-safety;
    my @findings;
    my Int $total-findings = 0;
    my Int $total-files = 0;
    my Int $total-failed-files = 0;
    my Bool $all-ok = True;

    for @specs -> %spec {
        my Str $name = %spec<name>;
        my Str $path = %spec<path>;
        my Bool $exists = $path.IO.e && $path.IO.d;
        unless $exists {
            $all-ok = False;
            @projects.push: %(
                name => $name, path => $path, ok => False, error => '目录不存在',
                files => 0, findings => 0, failed_files => 0,
                by_safety => %(), by_recipe => %(),
            );
            say "FAIL {$name}: 目录不存在 {$path}";
            next;
        }
        my $proc = run $raku, '-I' ~ $repo.add('lib').Str, $cli,
            'migrate', $path, '--target=' ~ $target, '--check', '--json',
            '--jobs=' ~ $jobs, :out, :err, :enc<utf8-c8>;
        my Str $out = $proc.out.slurp(:close);
        my Str $err = $proc.err.slurp(:close);
        my $doc = try { from-json($out) };
        if !$doc.defined || $doc !~~ Hash || !($doc<findings>:exists) {
            $all-ok = False;
            my Str $detail = $err.lines.grep(*.chars).head(2).join(' | ');
            @projects.push: %(
                name => $name, path => $path, ok => False,
                error => "reku migrate 输出解析失败（exit {$proc.exitcode}）"
                    ~ ($detail.chars ?? "：$detail" !! ''),
                files => 0, findings => 0, failed_files => 0,
                by_safety => %(), by_recipe => %(),
            );
            say "FAIL {$name}: reku migrate 调用/解析失败";
            next;
        }
        my @pf = @($doc<findings> // ());
        my %ps;
        my %pr;
        for @pf -> $f {
            my Str $safe = ($f<safety> // '').Str;
            my Str $rec = ($f<recipe> // '').Str;
            %ps{$safe}++;
            %pr{$rec}++;
            %by-safety{$safe}++;
            %by-recipe{$rec}++;
            my %x = %$f;
            %x<project> = $name;
            @findings.push(%x);
        }
        my Int $pf-count = @pf.elems;
        my Int $files = ($doc<files> // 0).Int;
        my Int $failed = ($doc<failed_files> // 0).Int;
        $total-findings += $pf-count;
        $total-files += $files;
        $total-failed-files += $failed;
        my Bool $p-ok = ?($doc<ok> // False) && $failed == 0;
        $all-ok = False unless $p-ok;
        @projects.push: %(
            name => $name, path => $path, ok => $p-ok,
            files => $files, findings => $pf-count, failed_files => $failed,
            by_safety => %ps, by_recipe => %pr,
        );
        say "{$p-ok ?? 'OK  ' !! 'FAIL'} {$name}: files={$files} findings={$pf-count} failed_files={$failed} "
            ~ "safe={%ps<safe> // 0} review={%ps<review> // 0} report-only={%ps<report-only> // 0}";
    }

    my %doc = %(
        schema      => 'reku-ecosystem-scan-1',
        kind        => 'ecosystem-scan',
        ok          => ?$all-ok,
        target      => $target,
        generated   => DateTime.now.Str,
        projects    => @projects.List,
        findings    => @findings.List,
        by_recipe   => %by-recipe,
        by_safety   => %by-safety,
        totals      => %(
            projects => @projects.elems,
            files => $total-files,
            findings => $total-findings,
            failed_files => $total-failed-files,
            safe => (%by-safety<safe> // 0).Int,
            review => (%by-safety<review> // 0).Int,
            report_only => (%by-safety<report-only> // 0).Int,
        ),
    );
    if $json.chars {
        my $path = $json.IO;
        $path.parent.mkdir(:parents) unless $path.parent.e;
        $path.spurt(to-json(%doc, :sorted-keys, :pretty(True)) ~ "\n", :enc('utf8'));
        say "==> 报告已写入：$path";
    }
    say "==> 总计：projects={@projects.elems} files={$total-files} findings={$total-findings} "
        ~ "safe={%by-safety<safe> // 0} review={%by-safety<review> // 0} report-only={%by-safety<report-only> // 0}";
    exit $all-ok ?? 0 !! 1;
}
