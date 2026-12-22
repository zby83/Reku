#!/usr/bin/env raku
# =============================================================================
# raku-pm-migrate-check —— 可选集成包装：给 raku-pm/CI 安装前调用的 6.e 迁移检查。
#
# 用法：
#   raku tools/raku-pm-migrate-check.raku <发行版目录> [--allow-review] [--json]
#
# 调用 `reku migrate <dir> --target=6.e --check --json`，解析 JSON：
#   - 存在 safe 可自动迁移项 → exit 1（提示运行 reku migrate --write）
#   - 存在 review 项且未给 --allow-review → exit 1（提示人工确认后 --unsafe）
#   - 只有 report-only / 无 findings → exit 0
#   - reku 自身调用失败/解析失败 → exit 2
# --json 时把聚合摘要以 JSON 打到 stdout（供 raku-pm 记录收据）。
# =============================================================================
use JSON::Fast;

my Bool $json = False;
my Bool $allow-review = False;
my @pos;
for @*ARGS -> $a {
    given $a {
        when '--json' { $json = True }
        when '--allow-review' { $allow-review = True }
        when '--help' | '-h' {
            say '用法：raku tools/raku-pm-migrate-check.raku <发行版目录> [--allow-review] [--json]';
            exit 0;
        }
        default { @pos.push($a) }
    }
}
if @pos.elems != 1 || !@pos[0].chars {
    say '用法：raku tools/raku-pm-migrate-check.raku <发行版目录> [--allow-review] [--json]';
    exit 2;
}
my Str $dir = @pos[0];

my $repo = $?FILE.IO.parent.parent;
my $cli = $repo.add('bin/reku.raku').Str;
my $raku = $*EXECUTABLE.Str;
my $proc = run $raku, $cli, 'migrate', $dir, '--target=6.e', '--check', '--json',
    :out, :err, :enc<utf8-c8>;
my Str $out = $proc.out.slurp(:close);
my Str $err = $proc.err.slurp(:close);
my $doc = try { from-json($out) };
if !$doc.defined || $doc !~~ Hash || !($doc<ok>:exists) {
    my Str $msg = "raku-pm-migrate-check: 无法解析 reku migrate 输出（exit {$proc.exitcode}）"
        ~ ($err.chars ?? "：{$err.lines[0]}" !! '');
    if $json {
        say to-json(%( schema => 'reku-pm-migrate-check-1', ok => False,
            error => $msg ), :sorted-keys);
    }
    else { note $msg }
    exit 2;
}

my @findings = @($doc<findings> // ());
my @safe = @findings.grep({ (.<safety> // '') eq 'safe' });
my @review = @findings.grep({ (.<safety> // '') eq 'review' });
my @report = @findings.grep({ (.<safety> // '') eq 'report-only' });
my Bool $block-safe = @safe.elems > 0;
my Bool $block-review = @review.elems > 0 && !$allow-review;
my Bool $ok = !$block-safe && !$block-review;
my Str $why = $ok ?? ''
    !! (@safe.elems > 0 ?? '存在 safe 迁移项：运行 reku migrate --write'
        !! '存在 review 迁移项：人工确认后运行 reku migrate --unsafe');

my %summary = %(
    schema        => 'reku-pm-migrate-check-1',
    ok            => ?$ok,
    kind          => 'migrate-check',
    target        => '6.e',
    dir           => $dir,
    total         => @findings.elems,
    safe          => @safe.elems,
    review        => @review.elems,
    report_only   => @report.elems,
    allow_review  => ?$allow-review,
    blocked       => ?(!$ok),
    error         => $why,
    migrate       => $doc,
);
if $json {
    say to-json(%summary, :sorted-keys);
}
else {
    say "migrate-check {$dir}: total={@findings.elems} safe={@safe.elems} "
        ~ "review={@review.elems} report-only={@report.elems} -> "
        ~ ($ok ?? 'OK' !! "BLOCKED（{$why}）");
    for @safe -> $f {
        say "  [safe] {$f<file>}:{$f<line>} {$f<recipe>} {$f<message>}";
    }
    for @review -> $f {
        say "  [review] {$f<file>}:{$f<line>} {$f<recipe>} {$f<message>}";
    }
    for @report -> $f {
        say "  [report-only] {$f<file>}:{$f<line>} {$f<recipe>}";
    }
}
exit $ok ?? 0 !! 1;
