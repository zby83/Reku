use Reku::Parse;
use Reku::AST::Serialize;
use Reku::AST::Diff;

# =============================================================================
# Reku::AST::Reduce —— 最小复现 reducer（有界行级贪心删减 + 超时/尝试上限）。
# 内置谓词：parse-error / deparse-fail / roundtrip-fail；只解析/DEPARSE，不执行用户程序。
# =============================================================================
unit module Reku::AST::Reduce;

our sub predicate-holds(
    Str:D $code,
    Str:D :$name = 'reduce.raku',
    Str:D :$kind = 'parse-error',
    --> Bool:D
) is export {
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
    --> Hash:D
) is export {
    die "未知 reducer 谓词：$kind" unless $kind eq any <parse-error deparse-fail roundtrip-fail>;
    unless predicate-holds($source, :$name, :$kind) {
        return %(
            schema => 'rakuast-json-1', ok => False, kind => 'reduce',
            predicate => $kind, error => "原始输入不满足谓词 $kind（无需缩减或谓词不符）",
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
            if predicate-holds($code, :$name, :$kind) {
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
        schema          => 'rakuast-json-1',
        ok              => True,
        kind            => 'reduce',
        predicate       => $kind,
        source          => $name,
        original_lines  => $source.lines.elems,
        reduced_lines   => @lines.elems,
        original_chars  => $source.chars,
        reduced_chars   => $reduced-src.chars,
        reduced_source  => $reduced-src,
        attempts        => $attempts,
        timed_out       => $timed-out,
        hit_attempt_cap => $hit-cap,
        elapsed_ms      => ((now - $start) * 1000).round(0.1),
    );
}
