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

sub valid-attr-token(Str:D $s --> Bool:D) {
    return False unless $s.chars > 2;
    my Str $sig = $s.substr(0, 1);
    my Str $tw = $s.substr(1, 1);
    return False unless $sig eq any('$', '@', '%');
    return False unless $tw eq any('.', '!');
    valid-ident($s.substr(2));
}

sub attr-prefix(Str:D $s --> Str:D) {
    valid-attr-token($s) ?? $s.substr(0, 2) !! '';
}

sub attr-base(Str:D $s --> Str:D) {
    valid-attr-token($s) ?? $s.substr(2) !! '';
}

sub norm-path(Str:D $p --> Str:D) {
    $p.subst('\\', '/', :g).lc;
}

#| 解析属性名：$.name / $!name 或 Class::$.name（后缀限定）。
sub split-attr-old(Str:D $old --> Hash:D) {
    if valid-attr-token($old) {
        return %( ok => True, token => $old, pkg => '' );
    }
    if $old.contains('::') {
        my @parts = $old.split('::');
        my Str $tok = @parts.tail.Str;
        if valid-attr-token($tok) {
            my @pkgs = @parts.head(*-1).List;
            return %( ok => False, error => "old 名称非法：$old" )
                unless @pkgs.elems && @pkgs.grep({ valid-ident($_) }).elems == @pkgs.elems;
            return %( ok => True, token => $tok, pkg => @pkgs.join('::') );
        }
    }
    %( ok => False );
}

sub symbol-category(%sym --> Str:D) {
    my Str $k = (%sym<kind> // '').Str;
    return 'attribute' if $k eq 'variable' && ((%sym<scope> // '').Str eq 'has');
    return 'variable' if $k eq 'variable';
    return 'method' if $k eq 'method' || $k eq 'submethod';
    return 'type' if $k eq 'class' || $k eq 'role';
    return 'subroutine' if $k eq 'subroutine';
    $k;
}

#| 解析 --at <文件:行:列>：命中声明符号（from..to），否则若该行只有一个可重命名符号则回退到它。
sub resolve-at-symbol(%scan, Str:D $at --> Hash:D) {
    unless $at ~~ /^ (.*) ':' (\d+) ':' (\d+) $/ {
        return %( ok => False, error => "--at 需要 <文件:行:列>（1 基）：$at" );
    }
    my Str $farg = ~$0;
    my Int $want-line = +$1;
    my Int $want-col = +$2;
    return %( ok => False, error => "--at 行列非法：$at" )
        if $want-line < 1 || $want-col < 1;

    my Str $root-str = %scan<root-io>.Str;
    my Str $want-rel = norm-path($farg);
    my $abs-io = $farg.IO.is-absolute ?? $farg.IO.absolute.IO !! $root-str.IO.add($farg).absolute.IO;
    my Str $want-abs = norm-path($abs-io.Str);
    my $rec;
    for @(%scan<files>) -> %pf {
        my Str $af = norm-path(%pf<file>);
        my Str $rf = norm-path(%pf<rel>);
        if $af eq $want-abs || $rf eq $want-rel || $af.ends-with('/' ~ $want-rel) {
            $rec = %pf;
            last;
        }
    }
    return %( ok => False, error => "--at 文件不在工作区索引中：$farg" ) unless $rec.defined;

    my Str $text = $rec<text>;
    my Int $pos = -1;
    my Int $ln = 1;
    my Int $cl = 1;
    for ^$text.chars -> $i {
        if $ln == $want-line && $cl == $want-col {
            $pos = $i;
            last;
        }
        my Str $ch = $text.substr($i, 1);
        if $ch eq "\n" || $ch eq "\r\n" {
            $ln++;
            $cl = 1;
        }
        else {
            $cl++;
        }
    }
    return %( ok => False, error => "--at 位置超出文件范围：$at" ) if $pos < 0;

    my Str $rec-file = norm-path($rec<file>);
    my @allowed = @(%scan<symbols>).grep(-> $s {
        my Str $k = ($s<kind> // '').Str;
        my Bool $kind-ok = so $k ~~ any('subroutine', 'method', 'submethod', 'class', 'role', 'variable');
        $kind-ok && norm-path(($s<file> // '').Str) eq $rec-file;
    }).List;

    my @hits = @allowed.grep({ ($_<from> // 0).Int <= $pos && $pos < ($_<to> // 0).Int }).List;
    if @hits.elems {
        my @sorted = @hits.sort({ ($^a<to> - $^a<from>) <=> ($^b<to> - $^b<from>) }).List;
        return %( ok => True, symbol => %(@sorted[0]), file => ($rec<rel> // '') );
    }

    my @line-hits = @allowed.grep({ ($_<line> // 0).Int == $want-line }).List;
    if @line-hits.elems == 1 {
        return %( ok => True, symbol => %(@line-hits[0]), file => ($rec<rel> // '') );
    }
    if @line-hits.elems > 1 {
        return %( ok => False,
            error => "--at 第 {$want-line} 行有 {@line-hits.elems} 个可重命名符号，请指定具体列：$at" );
    }
    %( ok => False, error => "--at 位置未命中任何可声明符号：$at" );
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
    Str $old is copy = '',
    Str $new is copy = '',
    Str :$at = '',
    --> Hash:D
) is export {
    my $root-io = $root.IO.absolute.IO;
    die "路径不存在：$root" unless $root-io.e;

    my $scan;
    my %target-symbol;
    my Str $category = '';
    my Str $symbol-kind = 'symbol';
    my Bool $is-var = False;
    my Bool $is-attr = False;
    my Str $attr-old-pkg = '';
    my Str $attr-old-token = '';

    if $at.chars {
        $scan = Reku::Workspace.new.scan($root-io.Str);
        my @parse-errors = @($scan<parse_errors> // ());
        if @parse-errors.elems {
            my %pe = %(@parse-errors[0]);
            return %(
                schema => 'rakuast-json-1', ok => False, kind => 'rename',
                stage => (%pe<stage> // 'parse'),
                error => (%pe<error> // '解析失败'),
            );
        }
        my %ar = resolve-at-symbol($scan, $at);
        unless %ar<ok> {
            return error-result((%ar<error> // '--at 解析失败').Str, 'symbol', '', $new);
        }
        %target-symbol = %(%ar<symbol>);
        $old = (%target-symbol<name> // '').Str;
        $category = symbol-category(%target-symbol);
        if !$new.chars {
            return error-result('rename --at 需要提供新名称', 'symbol', $old, $new);
        }
        # --at 模式允许对变量/属性传裸标识符，自动补原 sigil/twigil.
        if valid-ident($new) {
            if $category eq 'attribute' {
                my Str $pfx = attr-prefix($old);
                $new = $pfx ~ $new if $pfx.chars;
            }
            elsif $category eq 'variable' {
                $new = $old.substr(0, 1) ~ $new;
            }
        }
        if $category eq 'attribute' {
            $is-attr = True;
            $symbol-kind = 'attribute';
            my Str $pfx = attr-prefix($old);
            unless valid-attr-token($old) {
                return error-result("属性声明名非法：$old", 'attribute', $old, $new);
            }
            unless valid-attr-token($new) {
                return error-result("new 属性名非法：$new（示例：\$.full-name / \$!total）",
                    'attribute', $old, $new);
            }
            if attr-prefix($new) ne $pfx {
                return error-result("属性重命名需保留相同 sigil+twigil：old=$old（{$pfx}） new=$new",
                    'attribute', $old, $new);
            }
            if $old eq $new {
                return error-result("old 与 new 相同：$old", 'attribute', $old, $new);
            }
        }
        elsif $category eq 'variable' {
            $is-var = True;
            $symbol-kind = 'variable';
            unless valid-var-token($new) {
                return error-result(
                    "new 变量名非法：$new（示例：\$y / \@items / \%map；保留 sigil）",
                    'variable', $old, $new);
            }
            if $new.substr(0, 1) ne $old.substr(0, 1) {
                return error-result("变量重命名需保留相同 sigil：old=$old new=$new",
                    'variable', $old, $new);
            }
            if $old eq $new {
                return error-result("old 与 new 相同：$old", 'variable', $old, $new);
            }
        }
        else {
            my Str $errkind = $category eq 'method' ?? ((%target-symbol<kind> // 'method').Str)
                !! $category eq 'type' ?? ((%target-symbol<kind> // 'class').Str)
                !! 'subroutine';
            $symbol-kind = $errkind;
            unless valid-ident($new) {
                return error-result("new 标识符非法：$new", $errkind, $old, $new);
            }
            if $old eq $new {
                return error-result("old 与 new 相同：$old", $errkind, $old, $new);
            }
        }
    }
    else {
        my %ao = split-attr-old($old);
        if %ao<ok> {
            $is-attr = True;
            $symbol-kind = 'attribute';
            $attr-old-pkg = (%ao<pkg> // '').Str;
            $attr-old-token = (%ao<token> // '').Str;
            unless valid-attr-token($new) {
                return error-result(
                    "new 属性名非法：$new（示例：\$.full-name / \$!total；保留 sigil+twigil）",
                    'attribute', $old, $new);
            }
            if attr-prefix($new) ne attr-prefix($attr-old-token) {
                return error-result(
                    "属性重命名需保留相同 sigil+twigil：old={$attr-old-token} new=$new",
                    'attribute', $old, $new);
            }
            if $old eq $new {
                return error-result("old 与 new 相同：$old", 'attribute', $old, $new);
            }
        }
        elsif %ao<error>.defined {
            return error-result((%ao<error>).Str, 'attribute', $old, $new);
        }
        elsif $old.starts-with('$') || $old.starts-with('@') || $old.starts-with('%') {
            $is-var = True;
            $symbol-kind = 'variable';
            unless valid-var-token($new) {
                return error-result(
                    "new 变量名非法：$new（示例：\$y / \@items / \%map；保留 sigil）",
                    'variable', $old, $new);
            }
            if $new.substr(0, 1) ne $old.substr(0, 1) {
                return error-result("变量重命名需保留相同 sigil：old=$old new=$new",
                    'variable', $old, $new);
            }
            if $old eq $new {
                return error-result("old 与 new 相同：$old", 'variable', $old, $new);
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

        $scan = Reku::Workspace.new.scan($root-io.Str);
        my @parse-errors = @($scan<parse_errors> // ());
        if @parse-errors.elems {
            my %pe = %(@parse-errors[0]);
            return %(
                schema => 'rakuast-json-1', ok => False, kind => 'rename',
                stage => (%pe<stage> // 'parse'),
                error => (%pe<error> // '解析失败'),
            );
        }
    }
    my @parsed-files = @($scan<files>);

    my @edits-all;   # 每个元素 {file, from, to, replacement, kind}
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
    elsif $is-attr {
        my %decl;
        my Str $decl-file;
        my Str $attr-pkg;
        my Str $old-token;
        if %target-symbol.elems {
            %decl = %target-symbol;
            $decl-file = (%decl<file> // '').Str;
            $attr-pkg = (%decl<package> // '').Str;
            $old-token = (%decl<name> // '').Str;
        }
        else {
            my @attrs = @($scan<symbols>).grep(-> $s {
                my Str $k = ($s<kind> // '').Str;
                my Bool $ok = $k eq 'variable' && (($s<scope> // '') eq 'has')
                    && (($s<name> // '') eq $attr-old-token);
                if $ok && $attr-old-pkg.chars {
                    my Str $q = ($s<qualified> // '').Str;
                    $ok = $q eq ($attr-old-pkg ~ '::' ~ $attr-old-token)
                        || $q.ends-with('::' ~ $attr-old-pkg ~ '::' ~ $attr-old-token);
                }
                $ok;
            }).List;
            if @attrs.elems == 0 {
                return error-result("找不到属性声明：$old", 'attribute', $old, $new);
            }
            if @attrs.elems > 1 {
                return error-result(
                    "属性 $old 在工作区有 {@attrs.elems} 个声明（需唯一；可用 Class::\$!name 限定）",
                    'attribute', $old, $new);
            }
            %decl = %(@attrs[0]);
            $decl-file = (%decl<file> // '').Str;
            $attr-pkg = (%decl<package> // '').Str;
            $old-token = (%decl<name> // '').Str;
        }
        my Str $old-base = attr-base($old-token);
        my Str $new-base = attr-base($new);
        my Str $new-prefix = attr-prefix($new);
        unless $old-base.chars && $new-base.chars {
            return error-result("属性名非法：old=$old-token new=$new", 'attribute', $old, $new);
        }
        if attr-prefix($old-token) ne $new-prefix {
            return error-result("属性重命名需保留相同 sigil+twigil：old={$old-token} new=$new",
                'attribute', $old, $new);
        }
        my Str $new-qualified = $attr-pkg.chars ?? ($attr-pkg ~ '::' ~ $new) !! $new;

        for @($scan<symbols>) -> $s {
            my Str $sk = ($s<kind> // '').Str;
            my Str $sp = ($s<package> // '').Str;
            next unless $sp eq $attr-pkg;
            if $sk eq 'variable' && (($s<scope> // '') eq 'has') {
                my Str $nm = ($s<name> // '').Str;
                my Str $b = attr-base($nm);
                if $b eq $new-base && $nm ne $old-token {
                    return error-result("目标作用域已存在属性：{$new-qualified}",
                        'attribute', $old, $new);
                }
            }
            if ($sk eq 'method' || $sk eq 'submethod') && (($s<name> // '') eq $new-base) {
                return error-result("目标作用域已存在同名方法：{$attr-pkg}::{$new-base}",
                    'attribute', $old, $new);
            }
        }

        my Bool $public = $old-token.substr(1, 1) eq '.';
        if $new-prefix.substr(1, 1) eq '.' {
            for @($scan<symbols>) -> $s {
                my Str $sk = ($s<kind> // '').Str;
                my Bool $clash = False;
                if ($sk eq 'method' || $sk eq 'submethod') && (($s<name> // '') eq $new-base) {
                    $clash = True;
                }
                elsif $sk eq 'variable' && (($s<scope> // '') eq 'has') {
                    my Str $nm = ($s<name> // '').Str;
                    $clash = True if valid-attr-token($nm) && $nm.substr(1, 1) eq '.'
                        && attr-base($nm) eq $new-base
                        && !(($s<file> // '') eq $decl-file && ($s<from> // -1).Int == (%decl<from> // -2).Int);
                }
                if $clash {
                    return error-result(
                        "工作区已存在同名公开访问器：{$new-base}，调用可能歧义，保守拒绝",
                        'attribute', $old, $new);
                }
            }
        }
        if $public {
            for @($scan<symbols>) -> $s {
                my Str $sk = ($s<kind> // '').Str;
                if ($sk eq 'method' || $sk eq 'submethod')
                   && (($s<name> // '') eq $old-base) {
                    return error-result(
                        "公开属性访问器 {$old-base} 与方法声明同名，未做接收者类型推导，保守拒绝",
                        'attribute', $old, $new);
                }
            }
            for @($scan<symbols>) -> $s {
                next unless ($s<kind> // '') eq 'variable' && (($s<scope> // '') eq 'has');
                my Str $nm = ($s<name> // '').Str;
                next unless valid-attr-token($nm) && $nm.substr(1, 1) eq '.';
                next unless attr-base($nm) eq $old-base;
                next if ($s<file> // '') eq $decl-file && ($s<from> // -1).Int == (%decl<from> // -2).Int;
                return error-result(
                    "存在其它同名公开属性（{(($s<qualified> // '').Str) || $nm}），.{$old-base} 调用有歧义，保守拒绝",
                    'attribute', $old, $new);
            }
        }

        add-edit($decl-file, (%decl<from> // 0).Int, (%decl<to> // 0).Int, $new, 'declaration');

        my %text-of;
        for @parsed-files -> %pf { %text-of{%pf<file>} = %pf<text> }
        for @($scan<references>) -> $r {
            my Str $rkind = ($r<kind> // '').Str;
            my Str $rfile = ($r<file> // '').Str;
            my Str $txt = %text-of{$rfile} // '';
            if $rkind eq 'attribute-ref' && (($r<package> // '') eq $attr-pkg) {
                my Str $tok = ($r<name> // '').Str;
                next unless attr-base($tok) eq $old-base;
                my Int $from = $r<from>.Int;
                my Int $to = $r<to>.Int;
                next unless $from >= 0 && $to <= $txt.chars
                    && $txt.substr($from, $to - $from) eq $tok;
                add-edit($rfile, $from, $to, attr-prefix($tok) ~ $new-base, 'attribute-ref');
            }
            elsif $public && $rkind eq 'method-call' && (($r<name> // '') eq $old-base) {
                my Int $from = $r<from>.Int;
                my Int $to = $r<to>.Int;
                next unless $from >= 0 && $to <= $txt.chars
                    && $txt.substr($from, $to - $from) eq $old-base;
                add-edit($rfile, $from, $to, $new-base, 'call');
            }
            elsif $public && $rkind eq 'named-arg' && (($r<name> // '') eq $old-base) {
                my Int $from = $r<from>.Int;
                my Int $to = $r<to>.Int;
                next unless $from >= 0 && $to <= $txt.chars
                    && $txt.substr($from, $to - $from) eq $old-base;
                add-edit($rfile, $from, $to, $new-base, 'named-arg');
            }
        }
    }
    else {
        # 解析 old（支持 Package::name；类/角色/方法也可带父包限定）
        my Str $old-name = $old;
        my Str $old-pkg = '';
        if $old.contains('::') {
            my @parts = $old.split('::');
            $old-name = @parts.pop.Str;
            $old-pkg = @parts.join('::');
        }
        my Str $mode = '';
        my @subs;
        if %target-symbol.elems {
            $mode = $category eq 'subroutine' ?? 'sub'
                !! $category eq 'method' ?? 'method' !! 'type';
            @subs.push(%target-symbol) if $mode eq 'sub';
            $old-name = (%target-symbol<name> // $old-name).Str;
            $old-pkg = (%target-symbol<package> // '').Str if $mode eq 'sub';
        }
        else {
            @subs = @($scan<symbols>).grep(-> $s {
                ($s<kind> // '') eq 'subroutine' && ($s<name> // '') eq $old-name
                    && (!$old-pkg.chars || (($s<package> // '') eq $old-pkg));
            }).List;
            if @subs.elems {
                $mode = 'sub';
            }
            else {
                my @methods = @($scan<symbols>).grep(-> $s {
                    my Str $k = ($s<kind> // '').Str;
                    my Bool $ok = ($k eq 'method' || $k eq 'submethod')
                        && (($s<name> // '') eq $old-name);
                    if $ok && $old-pkg.chars {
                        my Str $q = ($s<qualified> // '').Str;
                        $ok = $q eq $old || $q.ends-with('::' ~ $old);
                    }
                    $ok;
                }).List;
                if @methods.elems {
                    $mode = 'method';
                }
                else {
                    my @types = @($scan<symbols>).grep(-> $s {
                        my Str $k = ($s<kind> // '').Str;
                        my Bool $ok = ($k eq 'class' || $k eq 'role')
                            && (($s<name> // '') eq $old-name);
                        if $ok && $old-pkg.chars {
                            my Str $q = ($s<qualified> // '').Str;
                            $ok = $q eq $old || $q.ends-with('::' ~ $old);
                        }
                        $ok;
                    }).List;
                    $mode = 'type' if @types.elems;
                }
            }
        }
        if !$mode.chars {
            return error-result("找不到子例程/方法/类/角色声明：$old", $symbol-kind, $old, $new);
        }

        if $mode eq 'sub' {
            if @subs.elems == 0 {
                return error-result("找不到子例程声明：$old", 'subroutine', $old, $new);
            }
            if @subs.elems > 1 {
                return error-result(
                    "子例程 $old 在工作区有 {@subs.elems} 个声明（需唯一，当前不支持 multi/同名不同包）",
                    'subroutine', $old, $new);
            }
            $symbol-kind = 'subroutine';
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
        elsif $mode eq 'method' {
            my Str $decl-name = $old-name;
            my Str $decl-pkg = $old-pkg;
            my @methods;
            if %target-symbol.elems {
                @methods.push(%target-symbol);
                $decl-name = (%target-symbol<name> // $decl-name).Str;
                $decl-pkg = (%target-symbol<package> // '').Str;
            }
            else {
                @methods = @($scan<symbols>).grep(-> $s {
                    my Str $k = ($s<kind> // '').Str;
                    my Bool $ok = ($k eq 'method' || $k eq 'submethod')
                        && (($s<name> // '') eq $decl-name);
                    if $ok && $decl-pkg.chars {
                        my Str $q = ($s<qualified> // '').Str;
                        $ok = $q eq $old || $q.ends-with('::' ~ $old);
                    }
                    $ok;
                }).List;
            }
            if @methods.elems == 0 {
                return error-result("找不到方法声明：$old", 'method', $old, $new);
            }
            if @methods.elems > 1 {
                return error-result(
                    "方法 $old 在工作区有 {@methods.elems} 个声明（需唯一；可用 Class::method 限定）",
                    'method', $old, $new);
            }
            my %decl = %(@methods[0]);
            my Str $decl-kind = (%decl<kind> // 'method').Str;
            $symbol-kind = $decl-kind;
            $decl-name = (%decl<name> // $decl-name).Str;
            my Str $pkg = (%decl<package> // '').Str;
            my Str $decl-file = (%decl<file> // '').Str;
            my Str $new-qualified = $pkg.chars ?? ($pkg ~ '::' ~ $new) !! $new;

            # 方法调用不做接收者类型推导：同名方法在工作区必须唯一（含 --at）
            my @same-name = @($scan<symbols>).grep(-> $s {
                my Str $k = ($s<kind> // '').Str;
                ($k eq 'method' || $k eq 'submethod') && (($s<name> // '') eq $decl-name);
            }).List;
            if @same-name.elems > 1 {
                return error-result(
                    "方法名 {$decl-name} 在工作区有 {@same-name.elems} 个声明（不做接收者类型推导，需工作区唯一）",
                    $symbol-kind, $old, $new);
            }
            # 与公开属性访问器同名歧义
            for @($scan<symbols>) -> $s {
                next unless ($s<kind> // '') eq 'variable' && (($s<scope> // '') eq 'has');
                my Str $nm = ($s<name> // '').Str;
                if valid-attr-token($nm) && $nm.substr(1, 1) eq '.' && attr-base($nm) eq $decl-name {
                    return error-result(
                        "方法名 {$decl-name} 与公开属性访问器同名，未做接收者类型推导，保守拒绝",
                        $symbol-kind, $old, $new);
                }
            }
            # 新方法名需在工作区保持唯一（方法调用不做接收者类型推导）
            for @($scan<symbols>) -> $s {
                my Str $sk = ($s<kind> // '').Str;
                if ($sk eq 'method' || $sk eq 'submethod') && (($s<name> // '') eq $new) {
                    return error-result("工作区已存在同名方法：{$new}（需工作区唯一）",
                        $symbol-kind, $old, $new);
                }
                if $sk eq 'variable' && (($s<scope> // '') eq 'has') {
                    my Str $nm = ($s<name> // '').Str;
                    if valid-attr-token($nm) && $nm.substr(1, 1) eq '.' && attr-base($nm) eq $new {
                        return error-result("工作区已存在同名公开属性访问器：{$new}，保守拒绝",
                            $symbol-kind, $old, $new);
                    }
                }
            }
            # 目标作用域冲突
            for @($scan<symbols>) -> $s {
                my Str $sk = ($s<kind> // '').Str;
                my Str $sp = ($s<package> // '').Str;
                next unless $sp eq $pkg;
                if ($sk eq 'method' || $sk eq 'submethod') && (($s<name> // '') eq $new) {
                    return error-result("目标作用域已存在方法：{$new-qualified}",
                        $symbol-kind, $old, $new);
                }
                if $sk eq 'variable' && (($s<scope> // '') eq 'has') {
                    my Str $nm = ($s<name> // '').Str;
                    if valid-attr-token($nm) && attr-base($nm) eq $new {
                        return error-result("目标作用域已存在同名属性访问器：{$pkg}::{$new}",
                            $symbol-kind, $old, $new);
                    }
                }
            }

            add-edit($decl-file, (%decl<from> // 0).Int, (%decl<to> // 0).Int, $new, 'declaration');

            my %text-of;
            for @parsed-files -> %pf { %text-of{%pf<file>} = %pf<text> }
            for @($scan<references>) -> $r {
                next unless ($r<kind> // '') eq 'method-call';
                next unless (($r<name> // '') eq $decl-name);
                my Str $rfile = ($r<file> // '').Str;
                my Str $txt = %text-of{$rfile} // '';
                my Int $from = $r<from>.Int;
                my Int $to = $r<to>.Int;
                next unless $from >= 0 && $to <= $txt.chars
                    && $txt.substr($from, $to - $from) eq $decl-name;
                add-edit($rfile, $from, $to, $new, 'call');
            }
        }
        else {
            my @types;
            if %target-symbol.elems {
                @types.push(%target-symbol);
            }
            else {
                @types = @($scan<symbols>).grep(-> $s {
                    my Str $k = ($s<kind> // '').Str;
                    my Bool $ok = ($k eq 'class' || $k eq 'role')
                        && (($s<name> // '') eq $old-name);
                    if $ok && $old-pkg.chars {
                        my Str $q = ($s<qualified> // '').Str;
                        $ok = $q eq $old || $q.ends-with('::' ~ $old);
                    }
                    $ok;
                }).List;
            }
            if @types.elems == 0 {
                return error-result("找不到类/角色声明：$old", 'class', $old, $new);
            }
            if @types.elems > 1 {
                return error-result(
                    "类/角色 $old 在工作区有 {@types.elems} 个声明（需唯一；可用 Package::Name 限定）",
                    'class', $old, $new);
            }
            my %decl = %(@types[0]);
            my Str $decl-kind = (%decl<kind> // 'class').Str;
            $symbol-kind = $decl-kind;
            my Str $decl-name = (%decl<name> // $old-name).Str;
            my Str $pkg = (%decl<package> // '').Str;
            my Str $decl-file = (%decl<file> // '').Str;
            my Str $qualified-old = $pkg.chars ?? ($pkg ~ '::' ~ $decl-name) !! $decl-name;
            my Str $new-qualified = $pkg.chars ?? ($pkg ~ '::' ~ $new) !! $new;

            for @($scan<symbols>) -> $s {
                my Str $sk = ($s<kind> // '').Str;
                next unless $sk eq any(<module class role grammar package>);
                next unless (($s<package> // '') eq $pkg) && (($s<name> // '') eq $new);
                return error-result("目标作用域已存在类型/包：{$new-qualified}",
                    $symbol-kind, $old, $new);
            }

            add-edit($decl-file, (%decl<from> // 0).Int, (%decl<to> // 0).Int, $new, 'declaration');

            my %text-of;
            for @parsed-files -> %pf { %text-of{%pf<file>} = %pf<text> }
            my %imports-of;
            for %($scan<imports>).kv -> $rel, @list {
                for @list -> $imp {
                    my $f = $imp<file>;
                    next unless $f.defined;
                    %imports-of{$f}.push(($imp<module> // '').Str);
                }
            }
            my %type-exports;
            for @($scan<symbols>) -> $s {
                my Str $sk = ($s<kind> // '').Str;
                next unless ($sk eq 'class' || $sk eq 'role') && ($s<default_export> // False);
                my Str $ep = ($s<package> // '').Str;
                next unless $ep.chars;
                %type-exports{$ep}{($s<name> // '').Str} = True;
            }
            my Bool $is-default-export = ?(%decl<default_export> // False);

            for @($scan<references>) -> $r {
                next unless ($r<kind> // '') eq 'type-ref';
                my Str $rfile = ($r<file> // '').Str;
                my Str $rname = ($r<name> // '').Str;
                my Str $rpkg = ($r<package> // '').Str;
                my Str $txt = %text-of{$rfile} // '';
                my Int $from = $r<from>.Int;
                my Int $to = $r<to>.Int;
                my Bool $match = False;
                my Int $edit-from = $from;
                if $pkg.chars && $rname eq $qualified-old {
                    $edit-from = $to - $decl-name.chars;
                    $match = True if $edit-from >= 0 && $to <= $txt.chars
                        && $txt.substr($edit-from, $decl-name.chars) eq $decl-name;
                }
                elsif $rname eq $decl-name {
                    my Bool $same-scope = ($rfile eq $decl-file) || !$pkg.chars
                        || $rpkg eq $pkg || $rpkg.starts-with($pkg ~ '::');
                    if $same-scope {
                        $match = $from >= 0 && $to <= $txt.chars
                            && $txt.substr($from, $to - $from) eq $decl-name;
                    }
                    elsif $pkg.chars && $is-default-export {
                        my @mods = @(%imports-of{$rfile} // ()).unique.List;
                        if $pkg (elem) @mods {
                            my Bool $ambig = False;
                            for @mods -> $mod {
                                next if $mod eq $pkg;
                                $ambig = True if (%type-exports{$mod}{$decl-name}:exists);
                            }
                            if $ambig {
                                return error-result(
                                    "文件同时导入多个导出类型 {$decl-name} 的模块，未限定类型引用有歧义：{pf_rel($scan, $rfile)}",
                                    $symbol-kind, $old, $new);
                            }
                            $match = $from >= 0 && $to <= $txt.chars
                                && $txt.substr($from, $to - $from) eq $decl-name;
                        }
                    }
                }
                if $match {
                    add-edit($rfile, $edit-from, $edit-from + $decl-name.chars, $new, 'type-ref');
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
