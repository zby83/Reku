use experimental :rakuast;
use Reku::Parse;

# =============================================================================
# Reku::Types —— 渐进类型检查 v1：单文件 Symbols + Types + Infer + reveal。
#
# 定位（DESIGN §4）：Raku 类型注解原生渐进，但全是运行时检查；Types 把
# **已存在的注解前置到静态期**。无注解代码零报错零输出（渐进契约），
# 有注解的「类型岛」内做推断与揭示。
#
# Phase 1 范围（ROADMAP）：
#   - Symbols：本文件声明的变量/参数/例程/常数符号表（含类型标注）
#   - Types：类型格节点（类名 + :D/:U + subset 细化），~~ 静态可比
#   - Infer：表达式 → 类型（字面量/变量/带注解初始化的 my）自底向上
#   - reveal：打印每个注解点推断出的类型（`reku types --reveal` 的引擎）
#
# v1 不做（DESIGN §4.3 裁剪）：Junction（视为未知）、EVAL/元编程（未知）、
# 隐式数值转换不报、multi 候选静态解析（Phase 2）、跨文件（Phase 3）。
#
# 实测 API 依据：docs/phase0-notes.md（Phase 0 探针全绿定论）+
# tools/probes/phase1-prep-probe.raku：
#   - 类型节点三形态：Type::Simple（.name）/ Type::Definedness
#     (.base-type + .definite) / Type::Subset 引用（名字 → 本文件 subset 表）
#   - 赋值判断：ApplyInfix.infix ~~ RakuAST::Assignment
#   - 参数名：.target.name（$a 形态）；具名另在 .names
#   - Name 字符串化：.canonicalize
#   - Var 引用：Var::Lexical.name（"$x" 带_sigil_ 形态）
#   - 字面量：IntLiteral→Int(:U 值语义按 :D 用)、RatLiteral→Rat、
#     StrLiteral→Str、BoolLiteral→Bool、NilLiteral→Nil
#   - subset 本体声明：Type::Subset（.name/.where/.of[Trait::Of].type）；
#     参数引用处 Type::Simple.is-resolved=True 且 .resolution 是
#     VarDeclaration::Implicit::Constant —— v1 走本文件 subset 表按名查
# =============================================================================

unit module Reku::Types;

# ---------------------------------------------------------------------------
# 类型格节点
# ---------------------------------------------------------------------------

#| 原生类型（含定宽）→ 装箱对应体（accepts 归一用；box/unbox 自动，互赋合法）。
my %native-to-box = (
    'int'    => 'Int',
    'num'    => 'Num',
    'str'    => 'Str',
    'uint'   => 'UInt',
    'int8'   => 'Int', 'int16'  => 'Int', 'int32' => 'Int', 'int64' => 'Int',
    'uint8'  => 'UInt', 'uint16' => 'UInt', 'uint32' => 'UInt', 'uint64' => 'UInt',
    'num32'  => 'Num', 'num64'  => 'Num',
);

#| 内置类型父类表（静态格用；只收实测/文档确定的边，宁缺勿滥）。
#| 缺的边方向是「放行」不是「误报」——accepts 只在能证明不兼容时才报。
my %supertype-of =
    'Int'     => <Numeric Real Cool Any Mu>,
    'UInt'    => <Int Numeric Real Cool Any Mu>,
    'Rat'     => <Rational Real Numeric Cool Any Mu>,
    'Num'     => <Real Numeric Cool Any Mu>,
    'Complex' => <Numeric Cool Any Mu>,
    'Bool'    => <Int Numeric Real Cool Any Mu>,
    'Str'     => <Cool Any Mu>,
    'Cool'    => <Any Mu>,
    'RakuAST::CompUnit' => <RakuAST::Node Any Mu>,
    'RakuAST::Node'     => <Any Mu>,
;

#| 本文件 subset 声明表：名字 → 基类名 + 谓词已知标志。
class Reku::Types::Subsets {
    has %!table;   # Str => %(:base(Str), :refined(Bool))
    #| 本文件 class → 父类名（Check/Infer 从 Symbols.class-parent 灌入；
    #| accepts 用它判子类 → 父类标注的兼容，Plan::Filter → Plan 实测）。
    has %!parents;

    method declare(Str:D $name, Str:D $base, Bool:D $refined --> Nil) {
        %!table{$name} = %( :$base, :$refined );
    }

    #| 灌入本文件 class 继承链（去重；父类只记直系——accepts 沿链上溯）。
    method set-parent(Str:D $class, Str:D $parent --> Nil) {
        %!parents{$class} = $parent;
    }

    #| 沿父链上溯找目标名（最多 8 层防环）；找到 = 子类兼容父类标注。
    method inherits(Str:D $class, Str:D $target --> Bool:D) {
        my $cur = $class;
        loop (my $i = 0; $i < 8; $i++) {
            my $p = %!parents{$cur};
            last unless $p.defined;
            return True if $p eq $target;
            $cur = $p;
        }
        False
    }

    method lookup(Str:D $name) { %!table{$name} }

    method base-of(Str:D $name) {
        %!table{$name}<base>
    }

    method refined-of(Str:D $name) {
        %!table{$name}<refined>
    }
}

#| 静态类型格节点：名义类名 + :D/:U + subset 细化。unknown = 类型未知（顶 Mu）。
class Reku::Types::T {
    #| 名义类名（"Int"、"Str"、"Pos" subset 名）；unknown 时 Nil。
    has Str:D $.name is required;
    #| Definedness：'D' | 'U' | ''（未标注）。（属性名 definite-flag：
    #| 构造器 definite() 与旧属性名 definite 撞名会屏蔽访问器，实测坑）
    has Str:D $.definite-flag = '';
    #| subset 细化谓词是否已知（v1 只记有没有，不结构求值——宁漏勿误）。
    has Bool:D $.refined = False;
    #| 泛型实参（`Array[Int]` → `(Int,)`；`Hash[Str, Int]` → `(Str, Int)`）。
    #| 空 = 非参数化（或参数未解析）——accepts 对空参数侧一律放行（宁漏勿误）。
    has Reku::Types::T @.params;

    my $unknown;

    #| 类型未知（Mu）：任何兼容检查对它放行。
    method unknown(--> Reku::Types::T:D) { $unknown //= self.new(:name<Mu>) }

    method is-unknown(--> Bool:D) { $!name eq 'Mu' }

    #| 从裸类名构造（未标注定义度）。
    method simple(Str:D $n --> Reku::Types::T:D) { self.new(:name($n)) }

    #| 标注了 :D / :U 的构造。
    method definite(Str:D $n, Bool:D $d --> Reku::Types::T:D) {
        self.new(:name($n), :definite-flag($d ?? 'D' !! 'U'))
    }

    #| 展示口径（reveal 输出 / 测试断言）。
    method gist-str(--> Str:D) {
        $!name ~ (@!params.elems
                    ?? '[' ~ @!params.map(*.gist-str).join(', ') ~ ']' !! '')
          ~ ($!definite-flag ?? ":$!definite-flag" !! '')
          ~ ($!refined ?? '(refined)' !! '')
    }

    #| 静态可比：self（被赋的值类型）能否满足 $target（目标标注）。
    #| 方向 = $value ~~ $target（phase0-notes §5：$b.ACCEPTS($a)）。
    #| 规则（宁漏勿误）：
    #|   - 任一侧 unknown → True（放行）
    #|   - 名义等名（不区分 subset 细化——Pos 是 Int 的细化，值侧带细化
    #|     不可能违反目标侧同名 subset，因为同一 subset 谓词同一求值）→ True
    #|   - subset 名 vs 基类：按本文件 subset 表展开到基类再比（structural，
    #|     防基类~~subset 的运行时 X:: 陷阱，phase0-notes §5）
    #|   - :D/:U：目标标 :D 而值侧标 :U（或值侧未标但声明容器标 :U）→ False；
    #|     其余组合不拦（值侧未标不等于 :U——不冤枉）
    method accepts(Reku::Types::T:D $target, Reku::Types::Subsets:D $subs
                   --> Bool:D) {
        return True if self.is-unknown || $target.is-unknown;
        # Nil 是特殊值：赋给/返回给任何标注都不炸（2026-12-15 实测：
        # `my Int $x = Nil` 得 Int 类型对象；`sub f(--> Int) { return Nil }`
        # 调用不抛）——raku-pm Fmt/Source.rakumod 的 `return Nil unless …`
        # 哨兵因此误报过，收这里。
        return True if $!name eq 'Nil' && $!definite-flag eq '';
        my $vname = $subs.base-of($!name) // $!name;
        my $tname = $subs.base-of($target.name) // $target.name;
        # 原生类型与装箱对应体自动 box/unbox，互相赋值合法（2026-12-14 实测：
        # my Int $y = 0; my int $n = 3; $y = $n / $n = $y 全通过）——
        # 把 int/num/str 归一到 Int/Num/Str 再比，否则误报（违反宁漏勿误）
        $vname = %native-to-box{$vname} // $vname;
        $tname = %native-to-box{$tname} // $tname;
        # UInt 是 Int 的非负子集：字面量/算式是 Int:D 时不追值域，按可能满足
        # 放行（否则 my UInt $v = 0、my uint64 $h = … 全误报；运行时自会查）
        return True if $vname eq 'Int' && $tname eq 'UInt';
        # 泛型实参（Array[Int] vs Array[Str]）：目标有参数 → 值侧也必须有参数
        # 且逐位 accepts（不变式，宁严——Array 是可写容器，协变会放跑
        # push 污染）；任一侧参数未知（空）→ 放行（宁漏勿误）。
        my $params-ok = True;
        if $target.params.elems && @!params.elems {
            if @!params.elems != $target.params.elems {
                $params-ok = False;
            } else {
                for @!params.kv -> $i, $vp {
                    $params-ok = False unless $vp.accepts($target.params[$i], $subs);
                }
            }
        }
        # 名义可比（含父类格方向 Int→Any 这类交给运行时确认的，v1 只做等名）：
        return $params-ok if $vname eq $tname;
        # 内置父类格（Int ~~ Numeric、Num ~~ Real、CompUnit ~~ Node…）：
        # 表只收确定的边，查不到就继续往下（放行方向，不误报）。
        return $params-ok if $tname ∈ (%supertype-of{$vname} // ());
        # 本文件类继承链（class-parent 灌入 Subsets）：`class Filter is Plan`
        # 返回 Filter 满足 `--> Plan`（Plan.rakumod 实测误报）
        return $params-ok if $subs.inherits($vname, $tname);
        # 原生数值互转（int → uint32 等）：运行时自动 coerce（实测通过）
        return $params-ok if (%native-to-box{$!name}:exists)
                   && (%native-to-box{$target.name}:exists);
        # 定义度硬冲突（唯一 v1 拦截的不兼容形态）
        return False if $target.definite-flag eq 'D'
                     && $!definite-flag eq 'U';
        # v1 不做名义父类格遍历（无运行时类型格查询，宁漏勿误）
        False
    }
}

#| 容器的元素类型：
#|   - `my Int @a`（@var）：标注本身就是元素类型 → 原样返回；
#|   - `my Array[Int] $a`（$var + 泛型实参）：实参 params[0]；
#|   - `my Hash[Str, Int] $h`：值类型 params[1]（Hash 参数序 K,V）；
#|   - 无泛型实参 → Nil（元素未知，调用方放行——宁漏勿误）。
our sub container-elem(Reku::Types::T $t, Str:D $varname --> Reku::Types::T) {
    return Nil unless $t.defined;
    return $t if $varname.starts-with('@') || $varname.starts-with('%');
    my @ps = @($t.params);
    return Nil unless @ps.elems;
    (@ps.elems > 1) ?? @ps[1] !! @ps[0];
}


# ---------------------------------------------------------------------------
# 符号表
# ---------------------------------------------------------------------------

#| 一个变量符号：名字（sigil 全形态 "$x"）、类型（Nil = 无标注）、
#| 定义度来源、声明行号。
class Reku::Types::VarSym {
    has Str:D $.name is required;   # "$x" / "@d" / "%h"
    has Reku::Types::T $.type;      # Nil = 无标注
    has Str:D $.scope is required;  # "my" | "our" | "state"…
    has Int:D $.line is required;   # 0 基
    #| 标注里的 :D/:U 已折进 type；这里记未标定义度时声明是否带值初始化
    #| （推断用）。
    has Bool:D $.initialized = False;
    #| 类型来自显式标注（True）还是初始化器推断（False）——
    #| default 档只拿 annotated=True 的当赋值约束（DESIGN 三档语义）。
    has Bool:D $.annotated = False;
}

#| 一个例程符号：名（sub "&f" / method ".m" 形态）、签名参数类型、返回标注。
class Reku::Types::SubSym {
    has Str:D $.name is required;          # "&f" / ".m"
    has Int:D $.line is required;
    #| 位置参数类型表（按序，元素 Reku::Types::T，无标注 Nil）。
    has @.param-types;
    #| 返回类型标注（Nil = 未标）。
    has Reku::Types::T $.return-type;
    #| 公开 API：our / is export / 非 my method（strict-all 只查公开）。
    has Bool:D $.is-public = False;
    #| 参数名按序（W-STRICT 消息指认用；无名参数 Nil）。
    has @.param-names;
    #| 参数是否具名（Bool 按序；E-ARG 位置实参匹配时跳过具名参数）。
    has @.param-named;
}

#| 本文件符号表：变量 + 例程 + subset 表 + class 名（no-method 已知域）。
class Reku::Types::Symbols {
    has Reku::Types::VarSym:D @.vars;
    has Reku::Types::SubSym:D @.subs;
    has Reku::Types::Subsets:D $.subsets = Reku::Types::Subsets.new;
    #| 本文件声明的 class 名（Check no-method 的已知域判定用）。
    has Str:D @.classes;
    #| class → 父类名（`class Foo is Bar`；no-method 查继承方法面用）。
    has Str %.class-parent;

    #| 按名字查变量。同名多声明（不同作用域/不同标注）→ 未知（Nil）：
    #| 作用域遮蔽时 tail 是错的（实测：finding-key 的 Str:D $file 顶掉了
    #| lint-one 的 IO::Path $file → E-ARG 误报），宁漏勿误。
    method var(Str:D $name) {
        my @m = @!vars.grep(*.name eq $name);
        return Nil unless @m.elems;
        my @kinds = @m.map({ .type.defined ?? .type.gist-str !! '<untyped>' }).unique;
        return Nil if @kinds.elems > 1;
        @m.tail
    }

    #| 按名查例程（"f" 或 "&f" 均可）。
    method sub(Str:D $name) {
        my $want = $name.starts-with('&') ?? $name !! "&$name";
        @!subs.grep(*.name eq $want).tail
    }
}

# ---------------------------------------------------------------------------
# 主入口
# ---------------------------------------------------------------------------

#| 推断器：源码 → (Symbols, reveal 行列表)。
class Reku::Types::Infer {
    has Reku::Parsed:D $.parsed is required;
    #| strict 档：无标注但已推断出类型的容器也当赋值约束（岛内传播）。
    has Bool:D $.strict-infer = False;
    has Reku::Types::Symbols $!symbols;
    has @.reveals;   # { :line(Int), :name(Str), :kind(Str), :type(T) }

    submethod TWEAK(--> Nil) {
        $!symbols = Reku::Types::Symbols.new;
        self!scan($!parsed.ast, my %seen);
        # class 继承链灌进 Subsets（accepts 的子类→父类标注兼容用；
        # class-parent 在 scan 中填好，此时灌入即只读期）
        for $!symbols.class-parent.kv -> $c, $p {
            $!symbols.subsets.set-parent($c, $p);
        }
    }

    #| 符号表（扫描完成后只读使用）。
    method symbols(--> Reku::Types::Symbols:D) { $!symbols }

    # 全树扫描（visit-children 口径，phase0-notes G3：CompUnit 无 statements）
    method !scan(RakuAST::Node:D $node, %seen --> Nil) {
        return if %seen{$node.WHICH}++;
        self!on-node($node);
        $node.visit-children(-> $c {
            self!scan($c, %seen) if $c.defined && $c ~~ RakuAST::Node
        }) if $node.^find_method('visit-children');
    }

    method !line(RakuAST::Node:D $n --> Int:D) {
        my $o = $n.origin;
        ($o.defined && $o.from.defined) ?? $!parsed.line-of($o.from) !! 0
    }

    method !on-node(RakuAST::Node:D $n --> Nil) {
        # subset 声明 → subset 表（基类在 .traits 的 Trait::Of——实测 .of 是 Nil）
        if $n ~~ RakuAST::Type::Subset {
            my $name := try $n.name.canonicalize;
            my $base;
            for ($n.traits // ()) -> $trait {
                if $trait ~~ RakuAST::Trait::Of {
                    my $of-type = try $trait.type;
                    $base = $of-type.defined ?? $of-type.name.canonicalize !! Nil;
                }
            }
            self!subsets.declare($name, $base // 'Mu', $n.where.defined)
              if $name.defined;
            self!reveal($n, $name // '<subset>', 'subset',
              $base.defined ?? Reku::Types::T.simple($base)
                             !! Reku::Types::T.unknown);
            return;
        }
        # 变量声明
        if $n ~~ RakuAST::VarDeclaration::Simple {
            self!on-vardecl($n);
            return;
        }
        # 例程声明（Sub + Method——两者是 Routine 的平行子类、mro 互不
        # 包含，只查 Sub 会漏掉公开 API 的一半：方法）
        if $n ~~ RakuAST::Sub | RakuAST::Method {
            self!on-subdecl($n);
            return;
        }
        # class 声明 → 已知域（no-method 的本文件类型面；不 return——
        # class body 里的 method 仍要被 scan 到）
        if $n ~~ RakuAST::Class {
            # G2 坑：try{expr;CATCH} 丢值——赋值进块内
            my $cname;
            try { $cname = $n.name.canonicalize; CATCH { default { Nil } } };
            $!symbols.classes.push($cname)
              if $cname.defined && !$!symbols.classes.grep(* eq $cname).elems;
            # 父类（`class Foo is Bar`——值在 Trait::Is 的子节点：
            # is Exception → Type::Simple(Exception)，is export → Name
            # 节点，天然区分）——no-method 查继承方法面用
            if $cname.defined {
                for ($n.traits // []) -> $tr {
                    next unless $tr ~~ RakuAST::Trait::Is;
                    my $child;
                    $tr.visit-children(-> $c {
                        $child //= $c if $c.defined && $c ~~ RakuAST::Node;
                    });
                    next unless $child.defined
                                && $child ~~ RakuAST::Type::Simple;
                    my $pname;
                    try { $pname = $child.name.canonicalize;
                        CATCH { default { Nil } } };
                    if $pname.defined {
                        $!symbols.class-parent{$cname} = $pname;
                        last;
                    }
                }
            }
        }
        # 赋值语句（reveal 赋值点两侧类型）
        if $n ~~ RakuAST::ApplyInfix
            && ($n.infix // Nil) ~~ RakuAST::Assignment {
            self!on-assignment($n);
            return;
        }
        # ApplyPostfix 形态的赋值（%h<key> = …）：载体是 ApplyPostfix，
        # 其 postfix 的 .assignee 非空（实测 assignee=IntLiteral(3)）
        if $n ~~ RakuAST::ApplyPostfix {
            # G2 坑：try 块内末表达式 sink 丢值，必须赋值进块内（实测）
            my $assignee;
            try { $assignee = $n.postfix.assignee; CATCH { default { Nil } } };
            if $assignee.defined {
                self!on-postfix-assignment($n, $assignee);
                return;
            }
        }
    }

    method !subsets(--> Reku::Types::Subsets:D) { $!symbols.subsets }

    # --- 变量声明 ---------------------------------------------------------
    method !on-vardecl(RakuAST::VarDeclaration::Simple $d --> Nil) {
        my $name := $d.name;                      # "$x" 全形态
        my $line = self!line($d);
        my $t = self!type-node-to-T($d.type);
        # 无标注 + 有初始化 → 推断（字面量直推）
        my $init = $d.initializer;
        my $inferred;
        if !$t.defined && $init.defined {
            # Initializer::Assign 的首子节点 = 值表达式
            my $first;
            $init.visit-children(-> $c {
                if !$first.defined && $c ~~ RakuAST::Node { $first = $c }
            });
            $inferred = self!infer-expr($first);
        }
        my $sym = Reku::Types::VarSym.new(
          :$name, :type($t // $inferred // Reku::Types::T.unknown),
          :scope($d.scope), :$line,
          :initialized($init.defined.Bool),
          :annotated($t.defined.Bool));
        $!symbols.vars.push($sym) unless $d.name.starts-with('$=');
        # reveal：有标注（或推出来了）就揭示
        if ($t // $inferred // Nil).defined
            && !$d.name.starts-with('$=') {
            self!reveal($d, $name, 'var', $t // $inferred);
        }
        # 【初始化器类型检查】有标注 + 初始化器（=）→ 值类型要满足标注
        #（对拍：my Int $t = "s" 运行时真炸 X::TypeCheck::Binding）
        if $t.defined && $init.defined
            && $init ~~ RakuAST::Initializer::Assign && !$init.is-binding {
            my $first;
            $init.visit-children(-> $c {
                if !$first.defined && $c ~~ RakuAST::Node { $first = $c }
            });
            my $rt := self!infer-expr($first);
            if $rt.defined && !$rt.is-unknown {
                my $ok = $rt.accepts($t, self!subsets);
                self!reveal($d, $name, 'assign', $t, :$ok, :$rt)
                  unless $ok;
            }
        }
    }

    # --- 例程声明 ---------------------------------------------------------
    method !on-subdecl(RakuAST::Routine $s --> Nil) {
        my $name := try $s.name.canonicalize;
        return unless $name.defined;
        my $line = self!line($s);
        # 可见性（strict-all 只查公开 API）：our / is export / 非 my method。
        # 顶层裸 sub 在 Raku 里默认 my（词法）——不算公开。
        #（:= 优先级高于 // 和 ||——绑定复合表达式必须括号包住）
        my $scope := (try { $s.scope } // '');
        my $exported := so ($s.traits // []).first(-> $t {
            $t.^name eq 'RakuAST::Trait::Is'
              && (try { $t.name.canonicalize }) eq 'export'
        });
        #（scope eq 'has' 不够——method !priv 的 private=True 也 must 排除，
        # Series 的 !source-frame 实测被当公开误报；BUILD/TWEAK 是 submethod
        #（Submethod 是 Method 子类，实测 mro），构造器不是 API 契约）
        my $is-public := ($scope eq 'our' || $scope eq 'has' || $exported)
                         && !($s.?private // False)
                         && $s !~~ RakuAST::Submethod;
        my $sig = $s.signature;
        my @ptypes;
        my @pnames;
        my @pnamed;
        for ($sig.parameters // ()) -> $param {
            # 无标注参数的 type 是 Type::Setting("Any")——视为未标注
            my $t = $param.type ~~ RakuAST::Type::Setting
              ?? Nil !! self!type-node-to-T($param.type);
            @ptypes.push($t);
            my $pname = try $param.target.name;
            @pnames.push($pname // Nil);
            my $is-named = False;
            try { $is-named = so $param.named; CATCH { default { Nil } } };
            @pnamed.push($is-named);
            # 参数有标注 → reveal（参数即类型岛入口）
            if $t.defined && !$t.is-unknown && $pname.defined {
                self!reveal($param, $pname, 'param', $t);
            }
        }
        # returns 声明：两种形态载体不同（2026-12-15 实测反转了 v0.3 的
        # 记录）——`returns Int` → traits 的 RakuAST::Trait::Returns（t/03
        # 阳性走这条）；`--> Int` → **signature.returns**（traits 为空，
        # Duckula 主流风格，此前提取恒 Nil → strict-all 误报 + E-RET 对
        # --> 形态一直失效）。两处都查。
        my $ret;
        my $sig-node = $s.signature;
        if $sig-node.defined && $sig-node.returns.defined {
            $ret = self!type-node-to-T($sig-node.returns);
        }
        unless $ret.defined {
            for ($s.traits // ()) -> $trait {
                if $trait ~~ RakuAST::Trait::Returns {
                    $ret = self!type-node-to-T($trait.type);
                }
            }
        }
        if $ret.defined && !$ret.is-unknown {
            self!reveal($s, "&$name", 'return', $ret);
        }
        # 名形态：sub "&f" / method ".m"（对齐 Stubs 惯例；E-RET/E-ARG 按
        # "&f" 键查表 → method 入表零干扰）
        my $key := (($s ~~ RakuAST::Method ?? '.' !! '&') ~ $name);
        $!symbols.subs.push: Reku::Types::SubSym.new(
          :name($key), :$line, :param-types(@ptypes.List),
          :param-names(@pnames.List), :param-named(@pnamed.List),
          :return-type($ret // Nil), :$is-public);
    }

    # --- 赋值点 -----------------------------------------------------------
    # $strict-infer：strict 档下无标注但初始化器已推断出类型的容器也当约束
    # （岛内传播，DESIGN §4.4 三档）。default 档只查显式标注。
    method !on-assignment(RakuAST::ApplyInfix $n --> Nil) {
        my $lhs = $n.left;
        my $rhs = $n.right;
        my $lhs-name = self!var-name($lhs);
        return unless $lhs-name.defined;
        my $sym = $!symbols.var($lhs-name);
        my $lt := $sym.defined ?? $sym.type !! Nil;
        # default 档：类型必须来自显式标注（annotated）才当约束；
        # strict 档：初始化器推断的也当（岛内传播）
        return if $sym.defined && !$sym.annotated && !$!strict-infer;
        return if $sym.defined && !$sym.type.defined;          # 保险
        my $rt := self!infer-expr($rhs);
        my $line = self!line($n);
        if $lt.defined && $rt.defined && !$lt.is-unknown {
            my $ok = $rt.accepts($lt, self!subsets);
            self!reveal($n, $lhs-name, 'assign', $lt, :$ok, :$rt);
        }
    }

    # postcircumfix 赋值：%h<key> = 3 的 assignee 是右值本体
    method !on-postfix-assignment(RakuAST::ApplyPostfix $n, $assignee --> Nil) {
        my $lhs-name = self!var-name($n.operand);
        return unless $lhs-name.defined;
        my $sym = $!symbols.var($lhs-name);
        my $lt := $sym.defined ?? $sym.type !! Nil;
        return if $sym.defined && !$sym.annotated && !$!strict-infer;
        return if $sym.defined && !$sym.type.defined;
        my $rt := self!infer-expr($assignee);
        # 元素写入（`$a[0] = …` / `%h<k> = …`）：比的是元素类型——`Array[Int] $a`
        # 的标注是容器，元素 = 实参 Int（`$a[0] = 1` 合法）；`my Int @a` 的
        # 标注本身就是元素类型（container-elem 原样返回）。无泛型实参 → Nil
        # 放行（元素未知，宁漏勿误）。
        my $et := $lt.defined
          ?? Reku::Types::container-elem($lt, $lhs-name) !! Nil;
        if $et.defined && $rt.defined && !$et.is-unknown {
            my $ok = $rt.accepts($et, self!subsets);
            self!reveal($n, $lhs-name, 'assign', $et, :$ok, :$rt);
        }
    }

    # --- 表达式推断 -------------------------------------------------------
    method !infer-expr($node) {
        return Nil unless $node.defined && $node ~~ RakuAST::Node;
        given $node {
            when RakuAST::IntLiteral  { Reku::Types::T.definite('Int', True) }
            when RakuAST::RatLiteral  { Reku::Types::T.definite('Rat', True) }
            when RakuAST::StrLiteral  { Reku::Types::T.definite('Str', True) }
            # True/False 是 Term::Enum（枚举项引用，非字面量节点类）；
            # Nil 是 Type::Simple("Nil") 名字引用（phase1 探针实测）
            when RakuAST::Term::Enum  {
                Reku::Types::T.definite('Bool', True)
            }
            when RakuAST::Type::Simple {
                # my $c = Nil → Type::Simple("Nil")
                my $n = $node.name.canonicalize;
                $n eq 'Nil' ?? Reku::Types::T.simple('Nil') !! Nil
            }
            # 字符串包裹：QuotedString → 里面的 StrLiteral（其余 quoted 原样）
            when RakuAST::QuotedString {
                my $inner;
                $node.visit-children(-> $c {
                    if !$inner.defined && $c ~~ RakuAST::Node { $inner = $c }
                });
                self!infer-expr($inner)
            }
            when RakuAST::Var::Lexical {
                my $sym = $!symbols.var($node.name);
                $sym.defined ?? $sym.type !! Nil
            }
            # 带括号表达式/单元素列表：取首子节点推断
            when RakuAST::ApplyListInfix {
                # 多项列表（`return False, $rel` / `(a, b)`）→ 类型未知放行；
                # 只对单元素括号表达式取首节点推断（此前误把逗号列表当首项，
                # 导致 return 多值被误判 E-RET，Rakuish Search 实测）。
                my @elems;
                $node.visit-children(-> $c {
                    @elems.push($c) if $c ~~ RakuAST::Node
                                        && $c !~~ RakuAST::Infix;
                });
                return Reku::Types::T.unknown if @elems.elems != 1;
                self!infer-expr(@elems[0]);
            }
            # 方法调用：.new 返回接收者类型（operand 必是类型引用——非类型
            # 的 .new 编译器已拦，安全）；其余方法调用 v1 不追结果类型。
            when RakuAST::ApplyPostfix {
                my $p = $node.postfix;
                my $mname;
                if $p.^name eq 'RakuAST::Call::Method' {
                    try { $mname = $p.name.canonicalize;
                        CATCH { default { Nil } } };
                }
                if $mname.defined && $mname eq 'new' {
                    my $base = $node.operand;
                    # operand 实测是 Type::Simple（类型引用）；Term::Name 兼收
                    if $base.defined
                        && ($base ~~ RakuAST::Type::Simple
                            || $base ~~ RakuAST::Term::Name) {
                        my $bn;
                        try { $bn = $base.name.canonicalize;
                            CATCH { default { Nil } } };
                        return Reku::Types::T.simple($bn) if $bn.defined;
                    }
                    # `Array[Str].new`：operand 是 Type::Parameterized → 带实参返回
                    if $base.defined && $base ~~ RakuAST::Type::Parameterized {
                        my $pt := self!type-node-to-T($base);
                        return $pt if $pt.defined;
                    }
                    return self!infer-expr($base);
                }
                Nil
            }
            # 复合表达式（Infix 运算、方法调用、容器字面量……）→ 未知
            # （v1 裁剪：不追运算结果类型，宁漏勿误）
            default { Nil }
        }
    }

    # --- 类型节点 → T -----------------------------------------------------
    method !type-node-to-T($tn) {
        return Nil unless $tn.defined;
        given $tn {
            when RakuAST::Type::Definedness {
                my $base = $tn.base-type.name.canonicalize;
                Reku::Types::T.definite($base, $tn.definite)
            }
            when RakuAST::Type::Subset {
                # 直接内联的 subset 节点（my Rat $c where …）：基类在 .traits
                my $base;
                for ($tn.traits // ()) -> $trait {
                    if $trait ~~ RakuAST::Trait::Of {
                        my $of-type = try $trait.type;
                        $base = $of-type.defined ?? $of-type.name.canonicalize !! Nil;
                    }
                }
                Reku::Types::T.new(:name($base // 'Mu'), :refined($tn.where.defined.Bool))
            }
            when RakuAST::Type::Parameterized {
                # 泛型参数化类型：`Array[Int]` / `Hash[Str, Int]` / `Box[Int]`
                # （RakuAST::Type::Parameterized：.base-type + .args）。
                my $bname;
                try { $bname = $tn."base-type"().name.canonicalize }
                CATCH { default { Nil } };
                return Nil unless $bname.defined && $bname.chars;
                my @ps;
                my $args := try { $tn.args };
                if $args.defined {
                    $args.visit-children(-> $c {
                        if $c ~~ RakuAST::Node {
                            @ps.push(self!type-node-to-T($c) // Reku::Types::T.unknown);
                        }
                    });
                }
                Reku::Types::T.new(:name($bname), :params(@ps.List));
            }
            when RakuAST::Type::Simple {
                my $name := $tn.name.canonicalize;
                my $sub-base = self!subsets.base-of($name);
                # 引用本文件 subset → 基类名 + 细化标志
                $sub-base.defined
                  ?? Reku::Types::T.new(:name($sub-base),
                                        :refined((self!subsets.refined-of($name) // False).Bool))
                  !! Reku::Types::T.simple($name)
            }
            default { Nil }
        }
    }

    # --- 工具 -------------------------------------------------------------
    method !var-name($node) {
        if $node ~~ RakuAST::Var::Lexical { return $node.name }
        if $node ~~ RakuAST::ApplyPostfix {
            # 方法调用赋值 `$obj.attr = …` 不是给 $obj 赋值——跳过（否则
            # RHS 类型与 $obj 的标注比较 → 误报 E-ASSIGN，fire-fly 实测）。
            return Nil if $node.postfix ~~ RakuAST::Call::Method;
            # %h<key> = … 的左值在 .operand
            return self!var-name($node.operand);
        }
        Nil
    }

    method !reveal(RakuAST::Node:D $n, Str:D $name, Str:D $kind,
                   Reku::Types::T $type, Bool :$ok, Reku::Types::T :$rt --> Nil) {
        @!reveals.push: {
            :line(self!line($n) + 1), :$name, :$kind, :type($type.gist-str),
            :compat(($ok // True).Bool),
            :value-type($rt.defined ?? $rt.gist-str !! Nil),
        };
    }

    #| reveal 输出行（file:line 的 1 基行号 + 类型）。
    #| 去重：参数目标同时生成 VarDeclaration::Simple（实测），参数会以
    #| param + var 两个 kind 各 reveal 一次——已有 param 条目的 var 去掉。
    #| reveals 原始条目（Check 检查点直接消费）。
    method reveals(--> List) { @!reveals.List }

    #| 表达式推断（公开转发——Check 的 return-type / arg-type 检查点用）。
    method infer-expr-public(RakuAST::Node:D $node) { self!infer-expr($node) }

    method reveal-lines(--> List) {
        my %has-param = @!reveals.grep({ .<kind> eq 'param' })
            .map({ "$_<line>|$_<name>" }).Set;
        my @out;
        for @!reveals -> %r {
            my $key = %r<line> ~ '|' ~ %r<name>;
            my $dup = %r<kind> eq 'var' && ( %has-param{$key}:exists );
            next if $dup;
            my $base = "line %r<line>: %r<name> (%r<kind>) = %r<type>";
            @out.push(%r<kind> eq 'assign' && !%r<compat>
              ?? $base ~ "  ⚠ 值类型 %r<value-type> 可能不满足"
              !! $base);
        }
        @out.List
    }
}

#| 便捷入口：源码 → 推断结果对象。
our sub infer(
    Str:D $text,
    Str:D :$name = '<input>',
    --> Reku::Types::Infer:D
) is export {
    my $p = Reku::Parse::parse($text, :$name);
    Reku::Types::Infer.new(:parsed($p))
}

#| 便捷入口：reveal 行列表（渐进契约——无注解代码 → 空列表）。
our sub reveal(Str:D $text, Str:D :$name = '<input>' --> List) is export {
    infer($text, :$name).reveal-lines
}
