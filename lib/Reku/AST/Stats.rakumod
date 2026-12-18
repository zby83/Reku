use Reku::Parse;
use Reku::AST::Serialize;
use Reku::AST::Schema;
use Reku::SourceFiles;

# =============================================================================
# Reku::AST::Stats —— AST 节点类型/稳定性/缺失 range 统计（文件或目录批量）。
# 输出 schema=rakuast-json-1，kind=stats；单文件解析失败计入 parse_errors，不崩。
# =============================================================================
unit module Reku::AST::Stats;

sub top-list(%counts, Int:D $top --> List:D) {
    my @items;
    for %counts.kv -> $type, $count {
        @items.push: %( type => $type, count => $count.Int );
    }
    @items = @items.sort({ $^b<count> <=> $^a<count> || $^a<type> cmp $^b<type> }).List;
    if $top > 0 && @items.elems > $top {
        @items = @items[0 ..^ $top].List;
    }
    @items.List;
}

#| 单个已解析文件的统计片段。
our sub stats-for-parsed(
    Reku::Parsed $parsed,
    Str:D :$file = '',
    --> Hash:D
) is export {
    my $doc = serialize($parsed);
    my @nodes = @($doc<nodes>);
    my %by-type;
    my %by-stab = %( stable => 0, provisional => 0, unsupported => 0 );
    my Int $unsupported = 0;
    my Int $no-range = 0;
    for @nodes -> $n {
        my Str $t = ($n<type> // '').Str;
        %by-type{$t} = (%by-type{$t} // 0) + 1;
        if $n<unsupported> {
            %by-stab<unsupported>++;
            $unsupported++;
        }
        else {
            my Str $s = ($n<stability> // 'stable').Str;
            %by-stab{$s} = (%by-stab{$s} // 0) + 1;
        }
        $no-range++ unless $n<range>.defined;
    }
    %(
        file        => ($file.chars ?? $file !! ($doc<source><path> // '')),
        chars       => ($doc<source><chars> // 0).Int,
        nodes       => @nodes.elems,
        by_type     => %by-type,
        by_stability => %by-stab,
        unsupported => $unsupported,
        no_range    => $no-range,
    );
}

#| 文件或目录的 AST 统计。
our sub ast-stats(Str:D $target, Int:D :$top = 20 --> Hash:D) is export {
    my $path = $target.IO.absolute.IO;
    die "路径不存在：$target" unless $path.e;
    my @files;
    my Bool $is-dir = $path.d;
    if $is-dir {
        @files = Reku::SourceFiles.new.discover($path).List;
    }
    elsif $path.f {
        @files = ($path,);
    }
    else {
        die "路径既不是文件也不是目录：$target";
    }
    my $lib = ($is-dir ?? $path !! (($path.parent.basename eq 'lib' && $path.parent.parent.d)
        ?? $path.parent.parent !! $path.parent)).add('lib');
    if $lib.d {
        CompUnit::RepositoryRegistry.use-repository(
            CompUnit::Repository::FileSystem.new(:prefix($lib.absolute.Str)));
    }

    my %by-type;
    my %by-stab = %( stable => 0, provisional => 0, unsupported => 0 );
    my Int $total-nodes = 0;
    my Int $total-chars = 0;
    my Int $unsupported = 0;
    my Int $no-range = 0;
    my Int $parsed-n = 0;
    my @parse-errors;
    my @file-results;

    for @files -> $f {
        my Str $abs = $f.absolute.Str;
        my Str $rel = $is-dir
            ?? (($f.relative($path.absolute) // $f.basename).Str.subst('\\', '/', :g))
            !! $f.basename;
        my $text = try { $f.slurp(:enc('utf8')) };
        if !$text.defined {
            @parse-errors.push: %( file => $rel, error => "读取失败：{$abs}" );
            next;
        }
        my $parsed = try { Reku::Parse::parse($text, :name($abs)) };
        my $perr = $!;
        if !$parsed.defined {
            @parse-errors.push: %(
                file => $rel,
                error => "解析失败：{$abs}\n" ~ ($perr.defined ?? $perr.message.Str !! '未知错误'),
            );
            next;
        }
        my %st = stats-for-parsed($parsed, :file($rel));
        $parsed-n++;
        $total-nodes += %st<nodes>.Int;
        $total-chars += %st<chars>.Int;
        $unsupported += %st<unsupported>.Int;
        $no-range += %st<no_range>.Int;
        for %(%st<by_type>).kv -> $t, $c { %by-type{$t} = (%by-type{$t} // 0) + $c.Int }
        for %(%st<by_stability>).kv -> $k, $c { %by-stab{$k} = (%by-stab{$k} // 0) + $c.Int }
        @file-results.push: %(
            file => $rel, chars => %st<chars>, nodes => %st<nodes>,
            unsupported => %st<unsupported>, no_range => %st<no_range>,
        );
    }

    %(
        schema       => 'rakuast-json-1',
        ok           => @parse-errors.elems == 0,
        kind         => 'stats',
        target       => $path.Str,
        files        => @files.elems,
        parsed_files => $parsed-n,
        failed_files => @parse-errors.elems,
        chars        => $total-chars,
        nodes        => $total-nodes,
        by_type      => %by-type,
        by_stability => %by-stab,
        unsupported  => $unsupported,
        no_range     => $no-range,
        top          => top-list(%by-type, $top),
        results      => @file-results.List,
        parse_errors => @parse-errors.List,
    );
}
