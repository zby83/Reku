use JSON::Fast;
use Reku::Parse;

# =============================================================================
# Reku::AST::Errors —— 解析错误上下文解释（只读诊断；不改变 Rakudo 无容错解析的事实）。
# 可选 --with-rakupp：若环境有 Raku++（或 REKU_RAKUPP 指定可执行文件），附带其
# `rakupp -c --json` 的结构化解析诊断；没有也不影响本功能。
# =============================================================================
unit module Reku::AST::Errors;

my Int $rakupp-seq = 0;

#| 调用 Raku++ 的结构化编译检查；不可用时返回 available=False，不抛错。
our sub check-with-rakupp(
    Str:D $text,
    Str:D :$name = '<input>',
    Str:D :$bin = '',
    --> Hash:D
) is export {
    my Str $exe = $bin.chars ?? $bin !! (%*ENV<REKU_RAKUPP> // 'rakupp');
    my Str $tmp-path = $*TMPDIR.add(
        "reku-rakupp-{$*PID}-" ~ (++$rakupp-seq) ~ '.raku'
    ).Str;
    my $tmp = $tmp-path.IO;
    $tmp.spurt($text, :enc('utf8'));
    LEAVE { try $tmp.unlink }

    my $proc;
    my $err;
    {
        my $p = try { run $exe, '-q', '-c', '--json', $tmp-path, :out, :err };
        $err = $!;
        $proc = $p;
    }
    unless $proc.defined && $proc ~~ Proc {
        my Str $reason = $err.defined ?? $err.message.Str !! '无法启动';
        return %(
            available => False,
            command   => $exe,
            reason    => $reason,
        );
    }
    my Str $out = $proc.out.slurp(:close);
    my Str $stderr = $proc.err.slurp(:close);
    if $proc.exitcode < 0 {
        return %(
            available => False,
            command   => $exe,
            reason    => "无法启动（exitcode {$proc.exitcode}）",
        );
    }
    my $parsed = try { from-json($out) };
    my @findings = $parsed ~~ Positional ?? $parsed.List !! ();
    my Str $ver = '';
    {
        my $vp = try { run $exe, '--version', :out, :err };
        if $vp.defined && $vp ~~ Proc {
            $ver = $vp.out.slurp(:close).trim.lines.head // '';
            try $vp.err.slurp(:close);
        }
    }
    my Str $trimmed-err = $stderr.trim;
    %(
        available => True,
        command   => $exe,
        version   => $ver,
        exitcode  => $proc.exitcode,
        ok        => $proc.exitcode == 0,
        findings  => @findings.List,
        stderr    => ($trimmed-err.chars > 500 ?? $trimmed-err.substr(0, 500) ~ '...' !! $trimmed-err),
    );
}

our sub explain-error(
    Str:D $file,
    Str:D $text,
    Bool :$with-rakupp = False,
    --> Hash:D
) is export {
    my $parsed = try { Reku::Parse::parse($text, :name($file)) };
    my $err = $!;
    if $parsed.defined {
        my %ok = %(
            schema    => 'rakuast-json-1',
            ok        => True,
            kind      => 'explain-error',
            source    => $file,
            parseable => True,
            message   => '解析成功，无错误',
        );
        %ok<rakupp> = check-with-rakupp($text, :name($file)) if $with-rakupp;
        return %ok;
    }

    my Str $msg = $err.defined ?? $err.message.Str !! '解析失败';
    my @lines = $text.lines.List;

    # 从报错文本提取行号/列号线索：
    #   `at <name>:<line>`
    #   `------> <line text><HERE><rest>`
    my Int $line = 0;
    my Int $col = 0;
    my Str $pre = '';
    if $msg ~~ /'at ' .*? ':' (\d+) / {
        $line = +$0;
    }
    if $msg ~~ /'------>' \s+ ([^\n]*) / {
        my Str $marker = ~$0;
        my Int $idx = $marker.index('HERE') // -1;
        if $idx > 0 {
            $pre = $marker.substr(0, $idx);
            $col = $pre.subst(/^ '------>' \s* /, '').chars + 1;
        }
        # 若行号缺失，用 <HERE> 上下文行匹配源文件
        if $line == 0 && $pre.chars {
            my Str $needle = $pre.trim;
            for @lines.kv -> $i, $l {
                if $needle.chars && $l.contains($needle) {
                    $line = $i + 1;
                    last;
                }
            }
        }
    }
    if $line == 0 && $msg ~~ /'line ' (\d+) / {
        $line = +$0;
    }

    # 前缀可解析到哪一行（最多回溯 10 行，避免大文件上反复解析）
    my Int $last-parseable = 0;
    if @lines.elems > 1 {
        my Int $start = max(0, @lines.elems - 10);
        for @lines.elems - 1 ... $start -> $k {
            next if $k <= 0;
            my Str $prefix = @lines[0 ..^ $k].join("\n");
            my $p = try { Reku::Parse::parse($prefix, :name($file ~ ' (prefix)')) };
            if $p.defined {
                $last-parseable = $k;
                last;
            }
        }
    }
    # 错误消息未带行号时：首个不可解析的前缀之后那行即疑似出错行
    if $line == 0 && $last-parseable > 0 && $last-parseable < @lines.elems {
        $line = $last-parseable + 1;
    }

    my @context;
    if $line > 0 && $line <= @lines.elems {
        my Int $from = max(1, $line - 2);
        my Int $to = min(@lines.elems, $line + 1);
        for $from .. $to -> $ln {
            @context.push: %(
                line    => $ln,
                text    => @lines[$ln - 1],
                current => $ln == $line,
            );
        }
    }

    my Str $first = $msg.lines[0] // $msg;
    my %res = %(
        schema               => 'rakuast-json-1',
        ok                   => False,
        kind                 => 'explain-error',
        source               => $file,
        parseable            => False,
        line                 => $line,
        column               => $col,
        error                => $first,
        message              => $msg,
        context              => @context.List,
        pointer_line         => $line,
        last_parseable_line  => $last-parseable,
    );
    %res<rakupp> = check-with-rakupp($text, :name($file)) if $with-rakupp;
    %res;
}
