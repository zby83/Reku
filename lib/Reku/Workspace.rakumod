use Reku::SourceFiles;
use Reku::Parse;
use Reku::AST::Serialize;
use experimental :rakuast;

# =============================================================================
# Reku::Workspace —— 项目级符号/引用/依赖索引（供 Rename 等消费）。
#
# 对外：
#   Reku::Workspace.new.index($root)   纯 JSON 友好索引（schema=reku-workspace-1）
#   workspace-index($root)             同上，函数式入口
#   Reku::Workspace.new.scan($root)    内部扫描结果（含 parsed/text/doc，Rename 用）
#
# 索引内容：
#   files / modules / symbols / references / imports / parse_errors / unresolved
#   symbols 覆盖 module/class/role/grammar/package/subroutine/method/submethod/variable；
#   每条带 kind + package 限定名 + file/from/to/line/col + exported/default_export；
#   references 覆盖 Call::Name（含命名空间限定）、Var::Lexical、Call::Method；
#   imports 记录 use/require 的模块名与位置。
#
# 原则：宁可漏报；解析失败的文件记录 parse_errors，不中断其他文件索引。
# =============================================================================
unit class Reku::Workspace;

my @PKG-TYPES = <RakuAST::Module RakuAST::Class RakuAST::Role
                 RakuAST::Grammar RakuAST::Package>;
my %PKG-KIND = (
    'RakuAST::Module'  => 'module',
    'RakuAST::Class'   => 'class',
    'RakuAST::Role'    => 'role',
    'RakuAST::Grammar' => 'grammar',
    'RakuAST::Package' => 'package',
);

sub is-word-char(Str:D $c --> Bool:D) {
    $c.chars == 1 && $c ~~ /^ <[A..Za..z0..9_]> $/;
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

sub find-token-in-range(
    Str:D $source,
    Int:D $from,
    Int:D $to,
    Str:D $token,
    --> Int
) {
    my Str $span = $source.substr($from, $to - $from);
    my Int $pos = 0;
    while (my $idx = $span.index($token, $pos)).defined {
        my Str $before = $idx > 0 ?? $span.substr($idx - 1, 1) !! '';
        my Str $after = $span.substr($idx + $token.chars, 1);
        my Bool $ok-before = !$before.chars || !is-word-char($before);
        my Bool $ok-after = !$after.chars || !is-word-char($after);
        return $from + $idx if $ok-before && $ok-after;
        $pos = $idx + 1;
    }
    Nil;
}

sub doc-indexes(%doc --> Hash:D) {
    my %by-id = @(%doc<nodes>).map(-> $n { $n<id> => $n });
    my %children;
    for @(%doc<nodes>) -> $n {
        my $p = $n<parent>;
        %children{$p}.push($n) if $p.defined;
    }
    %( by-id => %by-id, children => %children );
}

sub in-arglist-context(%node, %by-id --> Bool:D) {
    my $cur = %node<parent>;
    my Int $guard = 0;
    while $cur.defined && %by-id{$cur}.defined && $guard++ < 64 {
        my Str $t = (%by-id{$cur}<type> // '').Str;
        return True if $t eq 'RakuAST::ArgList';
        $cur = %by-id{$cur}<parent>;
    }
    False;
}

sub package-context(%node, %by-id --> Str:D) {
    my @names;
    my $cur = %node<parent>;
    while $cur.defined && %by-id{$cur}.defined {
        my $anc = %by-id{$cur};
        my Str $t = ($anc<type> // '').Str;
        if $t eq any(@PKG-TYPES) {
            my Str $nm = ($anc<fields><name> // '').Str;
            @names.unshift($nm) if $nm.chars;
        }
        $cur = $anc<parent>;
    }
    @names.join('::');
}

sub package-full-name(%node, %by-id --> Str:D) {
    my Str $parent = package-context(%node, %by-id);
    my Str $own = (%node<fields><name> // '').Str;
    return $parent if !$own.chars;
    $parent.chars ?? ($parent ~ '::' ~ $own) !! $own;
}

sub name-child(%decl, %chi, Str:D $expected --> Hash) {
    return Nil unless %decl<id>.defined;
    for @(%chi{%decl<id>} // ()) -> $c {
        next unless ($c<type> // '') eq 'RakuAST::Name';
        return $c if (($c<fields><name> // '').Str eq $expected);
    }
    Nil;
}

sub sub-export-flags(%decl, %chi, Str:D $text --> List:D) {
    my Bool $exported = False;
    my Bool $default-export = False;
    for @(%chi{%decl<id>} // ()) -> $c {
        next unless ($c<type> // '') eq 'RakuAST::Trait::Is';
        my $r = $c<range>;
        next unless $r.defined;
        my Str $txt = $text.substr($r<from>.Int, $r<to>.Int - $r<from>.Int).trim;
        if $txt ~~ /^ 'is' \s+ 'export' / {
            $exported = True;
            if $txt ~~ /^ 'is' \s+ 'export' \s* $/ {
                $default-export = True;
            }
        }
    }
    ($exported, $default-export);
}

sub rm-tree(IO::Path $d) {
    return unless $d.e;
    for $d.dir -> $c { $c.d ?? rm-tree($c) !! (try $c.unlink) }
    try $d.rmdir;
}

#| 内部扫描：解析工作区全部源文件并生成索引；保留 parsed/text/doc 供 Rename 使用。
method scan(Str:D $root --> Hash:D) {
    my $root-io = $root.IO.absolute.IO;
    die "路径不存在：$root" unless $root-io.e;

    my Bool $is-file = $root-io.f;
    my IO::Path $scan-root = $is-file ?? $root-io.parent !! $root-io;
    my @paths = $is-file
        ?? ($root-io,)
        !! Reku::SourceFiles.new.discover($root-io).List;
    die "没有发现源文件：$root" unless @paths.elems;

    my $project-root = $is-file
        ?? (($root-io.parent.basename eq 'lib' && $root-io.parent.parent.d)
            ?? $root-io.parent.parent !! $root-io.parent)
        !! $root-io;
    my $lib = $project-root.add('lib');
    if $lib.d {
        CompUnit::RepositoryRegistry.use-repository(
            CompUnit::Repository::FileSystem.new(:prefix($lib.absolute.Str)));
    }

    my @file-records;
    my @parse-errors;
    for @paths -> $f {
        my Str $abs = $f.absolute.Str;
        my Str $rel = $is-file
            ?? $f.basename
            !! (($f.relative($root-io.absolute) // $f.basename).Str.subst('\\', '/', :g));
        my $text = try { $f.slurp(:enc('utf8')) };
        my $rerr = $!;
        if !$text.defined {
            @parse-errors.push: %( file => $rel, stage => 'read',
                error => "读取失败：{($rerr.defined ?? $rerr.message.Str !! '未知错误')}" );
            next;
        }
        my $parsed = try { Reku::Parse::parse($text, :name($abs)) };
        my $perr = $!;
        if !$parsed.defined {
            @parse-errors.push: %( file => $rel, stage => 'parse',
                error => "解析失败：{$abs}\n" ~ ($perr.defined ?? $perr.message.Str !! '未知错误') );
            next;
        }
        my $doc = serialize($parsed);
        @file-records.push: %(
            file => $abs, rel => $rel, text => $text, parsed => $parsed, doc => $doc,
        );
    }

    my @symbols;
    my @references;
    my %imports;
    my @unresolved;
    my %modules;

    for @file-records -> %pf {
        my Str $abs = %pf<file>;
        my Str $rel = %pf<rel>;
        my Str $text = %pf<text>;
        my $doc = %pf<doc>;
        my %idx = doc-indexes($doc);
        my %by-id = %(%idx<by-id>);
        my %chi = %(%idx<children>);
        my @nodes = @($doc<nodes>);

        for @nodes -> $n {
            my Str $t = ($n<type> // '').Str;
            my $r = $n<range>;

            if $t eq any(@PKG-TYPES) {
                my Str $decl-name = ($n<fields><name> // '').Str;
                next unless $decl-name.chars;
                my Str $full = package-full-name($n, %by-id);
                my $name-node = name-child($n, %chi, $decl-name);
                my $nr = $name-node.defined ?? $name-node<range> !! $r;
                next unless $nr.defined;
                my %lc = pos-line-col($text, $nr<from>.Int);
                my ($exported, $default-export) = sub-export-flags($n, %chi, $text);
                @symbols.push: %(
                    name => $decl-name,
                    qualified => $full,
                    kind => %PKG-KIND{$t},
                    scope => ($n<fields><scope> // 'our').Str,
                    package => package-context($n, %by-id),
                    file => $abs, rel => $rel,
                    from => $nr<from>.Int, to => $nr<to>.Int,
                    line => %lc<line>, col => %lc<col>,
                    exported => $exported, default_export => $default-export,
                );
                if $t eq 'RakuAST::Module' {
                    %modules{$full} = $rel;
                }
            }
            elsif $t eq any(<RakuAST::Sub RakuAST::Method RakuAST::Submethod>) {
                my Str $decl-name = ($n<fields><name> // '').Str;
                next unless $decl-name.chars;
                my Str $pkg = package-context($n, %by-id);
                my Str $full = $pkg.chars ?? ($pkg ~ '::' ~ $decl-name) !! $decl-name;
                my $name-node = name-child($n, %chi, $decl-name);
                my $nr = $name-node.defined ?? $name-node<range> !! $r;
                next unless $nr.defined;
                my %lc = pos-line-col($text, $nr<from>.Int);
                my ($exported, $default-export) =
                    sub-export-flags($n, %chi, $text);
                my Str $kind = $t eq 'RakuAST::Sub' ?? 'subroutine'
                    !! $t eq 'RakuAST::Method' ?? 'method' !! 'submethod';
                @symbols.push: %(
                    name => $decl-name,
                    qualified => $full,
                    kind => $kind,
                    scope => ($n<fields><scope> // 'our').Str,
                    package => $pkg,
                    file => $abs, rel => $rel,
                    from => $nr<from>.Int, to => $nr<to>.Int,
                    line => %lc<line>, col => %lc<col>,
                    exported => $exported, default_export => $default-export,
                );
            }
            elsif $t eq 'RakuAST::VarDeclaration::Simple' {
                my Str $nm = ($n<fields><name> // '').Str;
                next unless $nm.chars;
                next unless $r.defined;
                my $tok = find-token-in-range($text, $r<from>.Int, $r<to>.Int, $nm);
                my Int $from = $tok.defined ?? $tok.Int !! $r<from>.Int;
                my Int $to = $from + $nm.chars;
                my %lc = pos-line-col($text, $from);
                my Str $pkg = package-context($n, %by-id);
                @symbols.push: %(
                    name => $nm,
                    qualified => ($pkg.chars ?? ($pkg ~ '::' ~ $nm) !! $nm),
                    kind => 'variable',
                    scope => ($n<fields><scope> // '').Str,
                    package => $pkg,
                    file => $abs, rel => $rel,
                    from => $from, to => $to,
                    line => %lc<line>, col => %lc<col>,
                    exported => False, default_export => False,
                );
            }
            elsif $t eq any(<RakuAST::Call::Name RakuAST::Call::Name::WithoutParentheses>) {
                my Str $full = ($n<fields><name> // '').Str;
                next unless $full.chars;
                my $name-node = name-child($n, %chi, $full);
                my $nr = $name-node.defined ?? $name-node<range> !! $r;
                next unless $nr.defined;
                my @parts = $full.split('::');
                my Str $unq = @parts.tail;
                my Str $kind = $full.index('::').defined ?? 'qualified-call' !! 'call';
                my %lc = pos-line-col($text, $nr<from>.Int);
                @references.push: %(
                    name => $full, unqualified => $unq, kind => $kind,
                    package => package-context($n, %by-id),
                    file => $abs, rel => $rel,
                    from => $nr<from>.Int, to => $nr<to>.Int,
                    line => %lc<line>, col => %lc<col>,
                );
            }
            elsif $t eq 'RakuAST::Call::Method' {
                my Str $mname = ($n<fields><name> // '').Str;
                next unless $mname.chars;
                my $name-node = name-child($n, %chi, $mname);
                my $nr = $name-node.defined ?? $name-node<range> !! $r;
                next unless $nr.defined;
                my %lc = pos-line-col($text, $nr<from>.Int);
                @references.push: %(
                    name => $mname, unqualified => $mname, kind => 'method-call',
                    package => package-context($n, %by-id),
                    file => $abs, rel => $rel,
                    from => $nr<from>.Int, to => $nr<to>.Int,
                    line => %lc<line>, col => %lc<col>,
                );
            }
            elsif $t eq 'RakuAST::Var::Lexical' {
                my Str $vname = ($n<fields><name> // '').Str;
                next unless $vname.chars;
                next unless $r.defined;
                my %lc = pos-line-col($text, $r<from>.Int);
                @references.push: %(
                    name => $vname, unqualified => $vname, kind => 'variable-ref',
                    package => package-context($n, %by-id),
                    file => $abs, rel => $rel,
                    from => $r<from>.Int, to => $r<to>.Int,
                    line => %lc<line>, col => %lc<col>,
                );
            }
            elsif $t eq 'RakuAST::Var::Attribute' {
                next unless $r.defined;
                my Str $tok = $text.substr($r<from>.Int, $r<to>.Int - $r<from>.Int).trim;
                next unless $tok.chars && $tok.starts-with('$');
                my %lc = pos-line-col($text, $r<from>.Int);
                @references.push: %(
                    name => $tok, unqualified => $tok, kind => 'attribute-ref',
                    package => package-context($n, %by-id),
                    file => $abs, rel => $rel,
                    from => $r<from>.Int, to => $r<to>.Int,
                    line => %lc<line>, col => %lc<col>,
                );
            }
            elsif $t eq 'RakuAST::Type::Simple' {
                my Str $full = ($n<fields><name> // '').Str;
                next unless $full.chars && $r.defined;
                my @parts = $full.split('::');
                my Str $unq = @parts.tail;
                my %lc = pos-line-col($text, $r<from>.Int);
                @references.push: %(
                    name => $full, unqualified => $unq, kind => 'type-ref',
                    package => package-context($n, %by-id),
                    file => $abs, rel => $rel,
                    from => $r<from>.Int, to => $r<to>.Int,
                    line => %lc<line>, col => %lc<col>,
                );
            }
            elsif $t eq 'RakuAST::FatArrow' {
                next unless $r.defined && in-arglist-context($n, %by-id);
                my Str $txt = $text.substr($r<from>.Int, $r<to>.Int - $r<from>.Int);
                if $txt ~~ /^ \s* (<[A..Za..z_]> <[A..Za..z0..9_-]>*) \s* '=>'/ {
                    my Str $key = ~$0;
                    my Int $kp = $txt.index($key);
                    if $kp.defined {
                        my Int $from = $r<from>.Int + $kp.Int;
                        my Int $to = $from + $key.chars;
                        my %lc = pos-line-col($text, $from);
                        @references.push: %(
                            name => $key, unqualified => $key, kind => 'named-arg',
                            package => package-context($n, %by-id),
                            file => $abs, rel => $rel,
                            from => $from, to => $to,
                            line => %lc<line>, col => %lc<col>,
                        );
                    }
                }
            }
            elsif $t eq any(<RakuAST::ColonPair::Value RakuAST::ColonPair::True RakuAST::ColonPair::False>) {
                next unless $r.defined && in-arglist-context($n, %by-id);
                my Str $txt = $text.substr($r<from>.Int, $r<to>.Int - $r<from>.Int);
                if $txt ~~ /^ ':' '!'? (<[A..Za..z_]> <[A..Za..z0..9_-]>*)/ {
                    my Str $key = ~$0;
                    my $kp = $txt.index($key, 1);
                    if $kp.defined {
                        my Int $from = $r<from>.Int + $kp.Int;
                        my Int $to = $from + $key.chars;
                        my %lc = pos-line-col($text, $from);
                        @references.push: %(
                            name => $key, unqualified => $key, kind => 'named-arg',
                            package => package-context($n, %by-id),
                            file => $abs, rel => $rel,
                            from => $from, to => $to,
                            line => %lc<line>, col => %lc<col>,
                        );
                    }
                }
            }
            elsif $t eq any(<RakuAST::Statement::Use RakuAST::Statement::Require>) {
                my $name-node = Nil;
                for @(%chi{$n<id>} // ()) -> $c {
                    if ($c<type> // '') eq 'RakuAST::Name' {
                        $name-node = $c;
                        last;
                    }
                }
                next unless $name-node.defined;
                my Str $mod = ($name-node<fields><name> // '').Str;
                next unless $mod.chars;
                my $nr = $name-node<range> // $r;
                my %lc = $nr.defined ?? pos-line-col($text, $nr<from>.Int) !! %( line => 1, col => 1 );
                my Str $kind = $t eq 'RakuAST::Statement::Use' ?? 'use' !! 'require';
                %imports{$rel}.push: %(
                    module => $mod, kind => $kind,
                    file => $abs, rel => $rel,
                    from => ($nr.defined ?? $nr<from>.Int !! 0),
                    to => ($nr.defined ?? $nr<to>.Int !! 0),
                    line => %lc<line>, col => %lc<col>,
                );
            }
        }
    }

    # 未解析的 import（指向工作区外/不存在模块；仅作提示，不参与自动改名）
    for %imports.kv -> $rel, @list {
        for @list -> $imp {
            my Str $mod = ($imp<module> // '').Str;
            next if %modules{$mod}:exists;
            @unresolved.push: %(
                kind => 'import', module => $mod,
                file => $rel, line => ($imp<line> // 1),
                reason => '模块未在工作区索引中声明（可能来自外部）',
            );
        }
    }

    # JSON 友好索引：file 使用相对路径
    my @index-symbols = @symbols.map(-> $s {
        %(
            id => "{$s<rel>}\x1E{$s<kind>}\x1E{$s<qualified>}\x1E{$s<from>}",
            name => $s<name>, qualified => $s<qualified>,
            kind => $s<kind>, scope => $s<scope>, package => $s<package>,
            file => $s<rel>, from => $s<from>, to => $s<to>,
            line => $s<line>, col => $s<col>,
            exported => $s<exported>, default_export => $s<default_export>,
        )
    }).List;
    my @index-refs = @references.map(-> $r {
        %(
            name => $r<name>, unqualified => $r<unqualified>, kind => $r<kind>,
            package => $r<package>, file => $r<rel>,
            from => $r<from>, to => $r<to>, line => $r<line>, col => $r<col>,
        )
    }).List;
    my %index-imports;
    for %imports.kv -> $rel, @list {
        %index-imports{$rel} = @list.map(-> $imp {
            %( module => $imp<module>, kind => $imp<kind>,
               from => $imp<from>, to => $imp<to>,
               line => $imp<line>, col => $imp<col> )
        }).List;
    }
    my @index-files = @file-records.map(*<rel>).List;
    my %counts = %(
        files => @index-files.elems,
        symbols => @index-symbols.elems,
        references => @index-refs.elems,
        imports => %index-imports.values.map(*.elems).sum // 0,
        parse_errors => @parse-errors.elems,
        unresolved => @unresolved.elems,
    );

    my %index = %(
        schema => 'reku-workspace-1',
        root => $root-io.Str,
        ok => @parse-errors.elems == 0,
        files => @index-files,
        modules => %modules,
        symbols => @index-symbols,
        references => @index-refs,
        imports => %index-imports,
        parse_errors => @parse-errors,
        unresolved => @unresolved,
        counts => %counts,
    );

    %(
        root => $root-io.Str,
        root-io => $root-io,
        is-file => $is-file,
        files => @file-records,
        symbols => @symbols,
        references => @references,
        imports => %imports,
        modules => %modules,
        parse_errors => @parse-errors,
        index => %index,
    );
}

#| 纯 JSON 友好索引（schema=reku-workspace-1）。
method index(Str:D $root --> Hash:D) {
    self.scan($root)<index>;
}

#| 函数式入口。
our sub workspace-index(Str:D $root --> Hash:D) is export {
    Reku::Workspace.new.index($root);
}
