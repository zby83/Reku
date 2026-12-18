use JSON::Fast;
use Reku::SourceFiles;
use Reku::Parse;
use Reku::AST::Serialize;
use Reku::Edit;
use Reku::Workspace;

# =============================================================================
# Reku::Rename —— 基于 Reku::Workspace 的保守符号重命名。
#
# 支持：
#   - 变量（$x/@a/%h）：文件内唯一声明（保持既有保守行为） + 词法引用；
#   - 子例程（old 可为裸名或 Package::old）：
#       * 工作区内唯一 Sub 声明（可带包限定消除歧义）；
#       * 声明名 token + 同文件/同包内未限定调用；
#       * 跨文件：目标 sub 为默认 is export、且调用方文件 use 了该模块时的
#         未限定调用与 &old 可调用引用；以及任意文件里的 Package::old 限定调用；
#       * 若调用方同时导入其它也默认导出同名 sub 的模块 → 保守报歧义；
#       * 目标作用域已有同名 sub 时拒绝。
#   - 所有改动经 Temp 工作区子进程重新 Parse 验证（支持跨文件模块改名：
#     先铺开修改后的模块文件，再验证消费方 use 导入）；
#   - --write 才落盘，默认 dry-run。
# =============================================================================
unit module Reku::Rename;

my constant VERIFY-DRIVER = q:to/DRIVER/;
use Reku::Parse;
use JSON::Fast;
my @args = @*ARGS;
my Str $root = @args.shift;
my Str $rel = @args.shift;
my IO::Path $root-io = $root.IO;
my $lib = $root-io.add('lib');
if $lib.d {
    CompUnit::RepositoryRegistry.use-repository(
        CompUnit::Repository::FileSystem.new(:prefix($lib.absolute.Str)));
}
my IO::Path $file = $root-io.add($rel);
chdir($root);
my $text = try { $file.slurp(:enc('utf8')) };
my $parsed = try { Reku::Parse::parse($text, :name($rel)) };
my $perr = $!;
my Bool $ok = ?$parsed.defined;
my Str $err = $ok ?? '' !! ($perr.defined ?? $perr.message.Str !! '解析失败');
say to-json(%( ok => $ok, error => $err ));
DRIVER

sub is-word-char(Str:D $c --> Bool:D) {
    $c.chars == 1 && $c ~~ /^ <[A..Za..z0..9_]> $/;
}

sub valid-ident(Str:D $s --> Bool:D) {
    $s.chars > 0
        && $s.substr($s.chars - 1, 1) ne '-'
        && so $s ~~ /^ <[A..Za..z_]> <[A..Za..z0..9_-]>* $/;
}

sub valid-var-token(Str:D $s --> Bool:D) {
    so $s ~~ /^ <[$@%]> <[.!]>? <[A..Za..z_]> <[A..Za..z0..9_]>* $/;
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

sub rm-tree(IO::Path $d) {
    return unless $d.e;
    for $d.dir -> $c { $c.d ?? rm-tree($c) !! (try $c.unlink) }
    try $d.rmdir;
}

sub ensure-dir(IO::Path $d) {
    return if $d.d;
    my $parent = $d.parent;
    ensure-dir($parent) if $parent.defined && $parent.Str ne $d.Str;
    try { $d.mkdir; }
}

#| 把修改后的工作区铺到临时目录，用干净子进程逐个重新 Parse 变更文件
#| （解决跨文件 use 模块时内存/磁盘仍是旧导出符号的问题）。
sub verify-changed-in-temp($scan, %after-by-abs, @file-results --> Hash:D) {
    my %out;
    my $vd = $*TMPDIR.add("reku-rename-verify-{$*PID}-" ~ now.floor.Int);
    $vd.mkdir;
    LEAVE { try rm-tree($vd) }

    for @($scan<files>) -> %pf {
        my Str $dest = $vd.add(%pf<rel>).Str;
        my IO::Path $dest-io = $dest.IO;
        ensure-dir($dest-io.parent);
        my Str $content = %after-by-abs{%pf<file>} // %pf<text>;
        try { $dest-io.spurt($content, :enc('utf8')); }
    }

    my Str $reku-lib = $?FILE.IO.parent.parent.Str;
    for @file-results -> %fr {
        my Str $rel = %fr<rel>;
        my $p = try {
            run $*EXECUTABLE.Str, "-I$reku-lib", '-e', VERIFY-DRIVER,
                $vd.Str, $rel, :out, :err;
        };
        my $perr = $!;
        if !$p.defined || !($p ~~ Proc) {
            %out{%fr<file>} = %(
                ok => False,
                error => "验证子进程启动失败：" ~ ($perr.defined ?? $perr.message.Str !! '未知错误'),
            );
            next;
        }
        my Str $out = $p.out.slurp(:close);
        my Str $err = $p.err.slurp(:close);
        my $j = try { from-json($out) };
        if $p.exitcode == 0 && $j.defined && $j ~~ Hash {
            %out{%fr<file>} = %(
                ok => ?($j<ok> // False),
                error => (($j<error> // '') ~ '').Str,
            );
        }
        else {
            my Str $detail = $err.lines.first(*.chars)
                // $out.lines.first(*.chars) // '未知错误';
            %out{%fr<file>} = %( ok => False, error => "验证子进程失败：{$detail}" );
        }
    }
    %out;
}

sub error-result(
    Str:D $msg,
    Str:D $kind = 'subroutine',
    Str:D $old = '',
    Str:D $new = '',
    --> Hash:D
) {
    %(
        schema => 'rakuast-json-1', ok => False, kind => 'rename',
        symbol_kind => $kind, old => $old, new => $new, error => $msg,
    );
}

#| 执行重命名。返回结构化结果；不直接写盘（由调用方按 write 选项落盘）。
our sub rename-workspace(
    Str:D $root,
    Str:D $old,
    Str:D $new,
    --> Hash:D
) is export {
    my $root-io = $root.IO.absolute.IO;
    die "路径不存在：$root" unless $root-io.e;

    my Bool $is-var = $old.starts-with('$') || $old.starts-with('@') || $old.starts-with('%');
    if $is-var {
        unless valid-var-token($new) {
            return error-result(
                "new 变量名非法：$new（示例：\$y / \@items / \%map；保留 sigil）",
                'variable', $old, $new);
        }
        if $new.substr(0, 1) ne $old.substr(0, 1) {
            return error-result("变量重命名需保留相同 sigil：old=$old new=$new",
                'variable', $old, $new);
        }
    }
    else {
        if $old.contains('::') {
            my @parts = $old.split('::');
            my @empties = @parts.grep({ $_.chars == 0 }).List;
            if @parts.elems < 2 || @empties.elems {
                return error-result("old 名称非法：$old", 'subroutine', $old, $new);
            }
            my Str $oname = @parts.tail;
            my @pkgs = @parts.head(*-1).List;
            unless valid-ident($oname)
               && (@pkgs.grep({ valid-ident($_) }).elems == @pkgs.elems) {
                return error-result("old 名称非法：$old", 'subroutine', $old, $new);
            }
        }
        elsif !valid-ident($old) {
            return error-result("old 名称非法：$old", 'subroutine', $old, $new);
        }
        unless valid-ident($new) {
            return error-result("new 标识符非法：$new", 'subroutine', $old, $new);
        }
        if $old eq $new {
            return error-result("old 与 new 相同：$old", 'subroutine', $old, $new);
        }
    }

    my $scan = Reku::Workspace.new.scan($root-io.Str);
    my @parse-errors = @($scan<parse_errors> // ());
    if @parse-errors.elems {
        my %pe = %(@parse-errors[0]);
        return %(
            schema => 'rakuast-json-1', ok => False, kind => 'rename',
            stage => (%pe<stage> // 'parse'),
            error => (%pe<error> // '解析失败'),
        );
    }
    my @parsed-files = @($scan<files>);

    my @edits-all;   # 每个元素 {file, from, to, replacement, kind}
    my Str $symbol-kind = $is-var ?? 'variable' !! 'subroutine';
    my %seen-edit;
    my sub add-edit(
        Str:D $file,
        Int:D $from,
        Int:D $to,
        Str:D $repl,
        Str:D $kind,
    ) {
        my Str $key = "{$file}\x1E{$from}\x1E{$to}\x1E{$repl}";
        return if %seen-edit{$key}++;
        @edits-all.push: %( file => $file, from => $from, to => $to,
                            replacement => $repl, kind => $kind );
    }

    if $is-var {
        my @decl-files;
        my @decl-edits;
        my Int $total-decls = 0;
        for @parsed-files -> %pf {
            my Str $text = %pf<text>;
            my $doc = %pf<doc>;
            for @($doc<nodes>) -> $n {
                next unless $n<type> eq 'RakuAST::VarDeclaration::Simple';
                my Str $nm = ($n<fields><name> // '').Str;
                next unless $nm eq $old;
                $total-decls++;
                my Str $scope = ($n<fields><scope> // '').Str;
                if $scope eq 'has' {
                    return error-result("不支持重命名属性声明（scope=has）：$old",
                        $symbol-kind, $old, $new);
                }
                my Bool $dynamic = $text.contains('EVAL') || $text.contains('::(') || $text.contains('MONKEY');
                if $dynamic {
                    return error-result("文件含 EVAL/间接查名，保守拒绝：{%pf<file>}",
                        $symbol-kind, $old, $new);
                }
                my $r = $n<range>;
                if !$r.defined {
                    return error-result("声明节点无 range：{%pf<file>}",
                        $symbol-kind, $old, $new);
                }
                my $tok-pos = find-token-in-range($text, $r<from>.Int, $r<to>.Int, $old);
                if !$tok-pos.defined {
                    return error-result("在声明 span 中找不到 $old：{%pf<file>} @ {$r<from>}",
                        $symbol-kind, $old, $new);
                }
                @decl-files.push(%pf<file>);
                @decl-edits.push: %( file => %pf<file>, from => $tok-pos.Int,
                                     to => $tok-pos.Int + $old.chars,
                                     replacement => $new, kind => 'declaration' );
                # 目标作用域冲突检查（同文件已有同名变量声明）
                for @($doc<nodes>) -> $n2 {
                    next unless $n2<type> eq 'RakuAST::VarDeclaration::Simple';
                    next unless (($n2<fields><name> // '') eq $new);
                    return error-result("目标作用域已存在变量声明：$new（{%pf<file>}）",
                        $symbol-kind, $old, $new);
                }
            }
        }
        if $total-decls != 1 || @decl-files.elems != 1 {
            my $err = $total-decls == 0 ?? "找不到变量声明：$old"
                !! "变量 $old 有 {$total-decls} 个声明（需唯一，当前不支持多作用域/遮蔽）";
            return error-result($err, $symbol-kind, $old, $new);
        }
        my Str $target-file = @decl-files[0];
        my %pf = @parsed-files.first({ .<file> eq $target-file });
        for @(%pf<doc><nodes>) -> $n {
            next unless $n<type> eq 'RakuAST::Var::Lexical';
            next unless (($n<fields><name> // '').Str eq $old);
            my $r = $n<range>;
            next unless $r.defined;
            add-edit($target-file, $r<from>.Int, $r<to>.Int, $new, 'reference');
        }
        for @decl-edits -> $e { add-edit($e<file>, $e<from>, $e<to>, $e<replacement>, $e<kind>); }
    }
    else {
        # 解析 old（支持 Package::old）
        my Str $old-name = $old;
        my Str $old-pkg = '';
        if $old.contains('::') {
            my @parts = $old.split('::');
            $old-name = @parts.pop.Str;
            $old-pkg = @parts.join('::');
        }
        my @subs = @($scan<symbols>).grep(-> $s {
            ($s<kind> // '') eq 'subroutine' && ($s<name> // '') eq $old-name
                && (!$old-pkg.chars || (($s<package> // '') eq $old-pkg));
        }).List;
        if @subs.elems == 0 {
            return error-result("找不到子例程声明：$old", $symbol-kind, $old, $new);
        }
        if @subs.elems > 1 {
            return error-result(
                "子例程 $old 在工作区有 {@subs.elems} 个声明（需唯一，当前不支持 multi/同名不同包）",
                $symbol-kind, $old, $new);
        }
        my %decl = %(@subs[0]);
        my Str $decl-file = (%decl<file> // '').Str;
        my Str $pkg = (%decl<package> // '').Str;
        my Str $qualified = (%decl<qualified> // $old-name).Str;
        my Str $new-qualified = $pkg.chars ?? ($pkg ~ '::' ~ $new) !! $new;

        for @($scan<symbols>) -> $s {
            next unless ($s<kind> // '') eq 'subroutine';
            next unless ($s<name> // '') eq $new;
            next unless (($s<package> // '') eq $pkg);
            return error-result("目标作用域已存在子例程：{$new-qualified}",
                $symbol-kind, $old, $new);
        }

        my %text-of;
        for @parsed-files -> %pf { %text-of{%pf<file>} = %pf<text> }

        my %imports-of;    # abs file => [module names]
        for %($scan<imports>).kv -> $rel, @list {
            for @list -> $imp {
                my $f = $imp<file>;
                next unless $f.defined;
                %imports-of{$f}.push(($imp<module> // '').Str);
            }
        }
        my %default-exports;   # package/module name => { sub-name => True }
        for @($scan<symbols>) -> $s {
            next unless ($s<kind> // '') eq 'subroutine' && ($s<default_export> // False);
            my Str $ep = ($s<package> // '').Str;
            next unless $ep.chars;
            %default-exports{$ep}{($s<name> // '').Str} = True;
        }

        # 声明名 token
        add-edit($decl-file, (%decl<from> // 0).Int, (%decl<to> // 0).Int, $new, 'declaration');

        my Bool $is-default-export = ?(%decl<default_export> // False);
        my Str $qualified-old = $pkg.chars ?? ($pkg ~ '::' ~ $old-name) !! $old-name;

        for @($scan<references>) -> $r {
            my Str $rkind = ($r<kind> // '').Str;
            my Str $rfile = ($r<file> // '').Str;
            my Str $rname = ($r<name> // '').Str;

            if $rkind eq 'qualified-call' {
                next unless $pkg.chars && $rname eq $qualified-old;
                my Str $txt = %text-of{$rfile} // '';
                my Int $to = $r<to>.Int;
                my Int $from = $to - $old-name.chars;
                next unless $from >= 0 && $to <= $txt.chars
                    && $txt.substr($from, $old-name.chars) eq $old-name;
                add-edit($rfile, $from, $to, $new, 'call');
            }
            elsif $rkind eq 'call' {
                next unless $rname eq $old-name;
                my Bool $match = False;
                if $rfile eq $decl-file && (($r<package> // '') eq $pkg) {
                    $match = True;
                }
                elsif $pkg.chars && $is-default-export {
                    my @mods = @(%imports-of{$rfile} // ()).unique.List;
                    if $pkg (elem) @mods {
                        my Bool $ambig = False;
                        for @mods -> $mod {
                            next if $mod eq $pkg;
                            $ambig = True if (%default-exports{$mod}{$old-name}:exists);
                        }
                        if $ambig {
                            return error-result(
                                "调用文件同时导入多个导出 $old-name 的模块，未限定调用有歧义：{pf_rel($scan, $rfile)}",
                                $symbol-kind, $old, $new);
                        }
                        $match = True;
                    }
                }
                add-edit($rfile, $r<from>.Int, $r<to>.Int, $new, 'call') if $match;
            }
            elsif $rkind eq 'variable-ref' {
                my Str $vname = '&' ~ $old-name;
                next unless $rname eq $vname;
                # 同文件已有 &old 变量声明时不冒险改
                my Bool $shadow = False;
                for @($scan<symbols>) -> $s {
                    if ($s<kind> // '') eq 'variable'
                       && ($s<name> // '') eq $vname
                       && ($s<file> // '') eq $rfile {
                        $shadow = True;
                        last;
                    }
                }
                next if $shadow;
                my Bool $match = False;
                if $rfile eq $decl-file && (($r<package> // '') eq $pkg) {
                    $match = True;
                }
                elsif $pkg.chars && $is-default-export {
                    my @mods = @(%imports-of{$rfile} // ()).unique.List;
                    if $pkg (elem) @mods {
                        my Bool $ambig = False;
                        for @mods -> $mod {
                            next if $mod eq $pkg;
                            $ambig = True if (%default-exports{$mod}{$old-name}:exists);
                        }
                        if $ambig {
                            return error-result(
                                "文件同时导入多个导出 $old-name 的模块，&$old-name 有歧义：{pf_rel($scan, $rfile)}",
                                $symbol-kind, $old, $new);
                        }
                        $match = True;
                    }
                }
                if $match {
                    my Str $txt = %text-of{$rfile} // '';
                    my Int $from = $r<from>.Int;
                    my Int $to = $r<to>.Int;
                    next unless $from >= 0 && $to <= $txt.chars
                        && $txt.substr($from, $to - $from) eq $vname;
                    add-edit($rfile, $from, $to, '&' ~ $new, 'callable-ref');
                }
            }
        }
    }

    # 按文件分组应用 + 临时工作区语法验证
    my %by-file;
    for @edits-all -> $e { %by-file{$e<file>}.push($e); }
    my @file-results;
    my @all-edits;
    my %after-by-abs;
    for @parsed-files -> %pf {
        my Str $fname = %pf<file>;
        my @es = @(%by-file{$fname} // ());
        next unless @es.elems;
        my $text = %pf<text>;
        my @text-edits = @es.sort({ $^a<from> <=> $^b<from> }).map(-> $e {
            text-edit($e<from>, $e<to>, $e<replacement>,
                :file($fname), :rule('rename'), :safety('safe'),
                :message("{$old} -> {$new}"))
        }).List;
        my $applied = apply-edits($text, @text-edits, :path($fname));
        %after-by-abs{$fname} = $applied.after;
        @file-results.push: %(
            file     => $fname,
            rel      => %pf<rel>,
            applied  => @($applied.applied).elems,
            skipped  => @($applied.skipped).elems,
            syntax_ok => False,
            after    => $applied.after,
            diff     => unified-diff($fname, $text, $applied.after),
            error    => '',
        );
        for @es -> $e {
            @all-edits.push: %(
                file => $fname, from => $e<from>, to => $e<to>,
                replacement => $e<replacement>, kind => $e<kind>,
            );
        }
    }

    my Bool $all-ok = True;
    if @file-results.elems {
        my %ver = try { verify-changed-in-temp($scan, %after-by-abs, @file-results) } // %();
        for @file-results.kv -> $i, %fr {
            my %v = %(%ver{%fr<file>} // %( ok => False, error => '未获得验证结果' ));
            my Bool $ok = ?(%v<ok> // False);
            @file-results[$i]<syntax_ok> = $ok;
            @file-results[$i]<error> = (%v<error> // '').Str;
            $all-ok = False unless $ok;
        }
    }

    %(
        schema      => 'rakuast-json-1',
        ok          => ?$all-ok,
        kind        => 'rename',
        root        => $scan<root-io>.Str,
        old         => $old,
        new         => $new,
        symbol_kind => $symbol-kind,
        changed     => @all-edits.elems > 0,
        edits       => @all-edits.List,
        files       => @file-results.List,
    );
}

# 辅助：按绝对路径查相对路径（错误信息用）
sub pf_rel($scan, Str:D $abs --> Str:D) {
    for @($scan<files>) -> %pf {
        return %pf<rel> if %pf<file> eq $abs;
    }
    $abs;
}
