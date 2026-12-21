use Reku::Parse;
use Reku::AST::Serialize;
use Reku::AST::Diff;

# =============================================================================
# Reku::AST::Reduce —— 最小复现 reducer（有界行级贪心删减 + 超时/尝试上限）。
# 内置谓词：parse-error / deparse-fail / roundtrip-fail；只解析/DEPARSE，不执行用户程序。
# 外部谓词：--predicate-cmd 显式给出命令（例如 `raku -c`），命令把候选源码文件
# 作为最后一个参数（或模板里的 {file}），退出码非 0 视为仍复现失败；每次尝试
# 独立子进程 + 超时清理，stderr 不污染结果。
# =============================================================================
unit module Reku::AST::Reduce;

my Int $external-seq = 0;

#| 简易 shell 分词：支持单/双引号包住带空格参数；不依赖外部 shell。
sub split-command(Str:D $cmd --> List:D) {
    my @tokens;
    my Str $cur = '';
    my Str $quote = '';
    my Bool $has = False;
    for $cmd.comb -> $ch {
        if $quote.chars {
            if $ch eq $quote { $quote = '' }
            else { $cur ~= $ch }
        }
        elsif $ch eq '"' || $ch eq "'" {
            $quote = $ch;
            $has = True;
        }
        elsif $ch ~~ /\s/ {
            if $cur.chars || $has {
                @tokens.push($cur);
                $cur = '';
                $has = False;
            }
        }
        else {
            $cur ~= $ch;
        }
    }
    die "谓词命令引号未闭合：$cmd" if $quote.chars;
    @tokens.push($cur) if $cur.chars || $has;
    @tokens.List;
}

#| 预检可执行文件（含 PATH 查找），避免 Proc::Async 对不存在命令产生未处理崩溃。
sub executable-available(Str:D $exe --> Bool:D) {
    my $direct = $exe.IO;
    return True if $direct.e && $direct.f;
    return False if $exe.contains('/') || $exe.contains('\\');
    my Str $sep = $*DISTRO.is-win ?? ';' !! ':';
    for (%*ENV<PATH> // '').split($sep) -> $dir {
        next unless $dir.chars;
        my $base = $dir.IO;
        for ($base.add($exe), $base.add($exe ~ '.exe'),
             $base.add($exe ~ '.bat'), $base.add($exe ~ '.cmd')) -> $cand {
            return True if $cand.e && $cand.f;
        }
    }
    False;
}

#| 跑外部谓词：候选源码写进临时文件，命令退出码非 0 即“仍满足谓词”。
sub external-predicate-holds(
    Str:D $code,
    Str:D $cmd,
    Real:D :$timeout = 10,
    --> Bool:D
) {
    my Str $tmp-path = $*TMPDIR.add(
        "reku-reduce-{$*PID}-" ~ (++$external-seq) ~ '.raku'
    ).Str;
    my $tmp = $tmp-path.IO;
    $tmp.spurt($code, :enc('utf8'));
    LEAVE { try $tmp.unlink }

    my @tokens = split-command($cmd);
    die '--predicate-cmd 为空' unless @tokens.elems;
    my Bool $had-placeholder = False;
    my @args = @tokens.map(-> Str $t {
        if $t.contains('{file}') {
            $had-placeholder = True;
            $t.subst('{file}', $tmp-path, :g);
        }
        else { $t }
    });
    @args.push($tmp-path) unless $had-placeholder;
    my Str $exe = @args.shift;
    die "外部谓词无法执行：$exe（找不到可执行文件）" unless executable-available($exe);

    my $proc = Proc::Async.new($exe, |@args, :out, :err);
    my @out;
    my @err;
    $proc.stdout.tap(-> $c { @out.push($c) });
    $proc.stderr.tap(-> $c { @err.push($c) });
    my $promise = $proc.start;

    await Promise.anyof($promise, Promise.in($timeout));
    if $promise.status ~~ Planned {
        try $proc.kill(9);
        try { await $promise };
        return False;
    }
    my $res;
    my $err;
    {
        my $r = try { await $promise };
        $err = $!;
        $res = $r;
    }
    unless $res.defined && $res ~~ Proc {
        my Str $detail = $err.defined ?? $err.message.Str !! '子进程未启动';
        die "外部谓词无法执行：$exe（$detail）";
    }
    $res.exitcode != 0;
}

our sub predicate-holds(
    Str:D $code,
    Str:D :$name = 'reduce.raku',
    Str:D :$kind = 'parse-error',
    Str:D :$predicate-cmd = '',
    Real:D :$predicate-timeout = 10,
    --> Bool:D
) is export {
    if $predicate-cmd.chars {
        return external-predicate-holds($code, $predicate-cmd, :timeout($predicate-timeout));
    }
    given $kind {
        when 'parse-error' {
            my $p = try { Reku::Parse::parse($code, :name($name)) };
            return !$p.defined;
        }
        when 'deparse-fail' {
            my $p = try { Reku::Parse::parse($code, :name($name)) };
            return False unless $p.defined;
            my $d = try { $p.ast.DEPARSE };
            return !$d.defined;
        }
        when 'roundtrip-fail' {
            my $p = try { Reku::Parse::parse($code, :name($name)) };
            return False unless $p.defined;
            my $rt = roundtrip-source($p);
            return !$rt<ok>;
        }
        default {
            die "未知 reducer 谓词：$kind（可选 parse-error / deparse-fail / roundtrip-fail）";
        }
    }
}

#| 行级贪心缩减：逐行尝试删除直到不动点（有 max-seconds / max-attempts 上限）。
our sub reduce-source(
    Str:D $source,
    Str:D :$name = 'reduce.raku',
    Str:D :$kind = 'parse-error',
    Int:D :$max-seconds = 30,
    Int:D :$max-attempts = 400,
    Str:D :$predicate-cmd = '',
    Real:D :$predicate-timeout = 10,
    --> Hash:D
) is export {
    my Bool $external = ?$predicate-cmd.chars;
    die "未知 reducer 谓词：$kind"
      unless $external || $kind eq any <parse-error deparse-fail roundtrip-fail>;

    my sub holds(Str:D $code --> Bool:D) {
        predicate-holds($code, :$name, :$kind,
            :$predicate-cmd, :$predicate-timeout);
    }

    unless holds($source) {
        my Str $what = $external ?? "外部谓词 $predicate-cmd" !! "谓词 $kind";
        return %(
            schema => 'rakuast-json-1', ok => False, kind => 'reduce',
            predicate => $external ?? $predicate-cmd !! $kind,
            predicate_kind => $external ?? 'external' !! $kind,
            error => "原始输入不满足$what（无需缩减或谓词不符）",
        );
    }

    my $start = now;
    my Int $attempts = 0;
    my @lines = $source.lines.List;
    my Bool $timed-out = False;
    my Bool $hit-cap = False;
    my Bool $changed = True;

    while $changed && @lines.elems > 1 {
        $changed = False;
        my Int $i = 0;
        while $i < @lines.elems && @lines.elems > 1 {
            if ((now - $start) > $max-seconds) {
                $timed-out = True;
                last;
            }
            if $attempts >= $max-attempts {
                $hit-cap = True;
                last;
            }
            my @cand = @lines.clone;
            @cand.splice($i, 1);
            $attempts++;
            my Str $code = @cand.join("\n") ~ "\n";
            if holds($code) {
                @lines = @cand;
                $changed = True;
            }
            else {
                $i++;
            }
        }
        last if $timed-out || $hit-cap;
    }

    my Str $reduced-src = @lines.join("\n") ~ "\n";
    %(
        schema             => 'rakuast-json-1',
        ok                 => True,
        kind               => 'reduce',
        predicate          => $external ?? $predicate-cmd !! $kind,
        predicate_kind     => $external ?? 'external' !! $kind,
        source             => $name,
        original_lines     => $source.lines.elems,
        reduced_lines      => @lines.elems,
        original_chars     => $source.chars,
        reduced_chars      => $reduced-src.chars,
        reduced_source     => $reduced-src,
        attempts           => $attempts,
        timed_out          => $timed-out,
        hit_attempt_cap    => $hit-cap,
        elapsed_ms         => ((now - $start) * 1000).round(0.1),
    );
}
