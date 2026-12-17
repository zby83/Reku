use experimental :rakuast;
use Reku::Parse;
use Reku::Types;
use Reku::Suppress;

# =============================================================================
# Reku::Check —— 渐进类型检查器 v2（DESIGN §4.4 五检查点 + §4.5 baseline）。
#
# 前提事实（Phase 1/2 实测）：RakuAST 编译期已拦「已知签名 + 异型直接实参」
# （Calling k(Str) will never work），所以 arg-type 检查器的真实增量在
# **编译器不查的形态**：
#   - 变量间接传参（无标注变量 → 有标注参数）——arg-type
#   - 显式 return X 与返回标注不符 —— return-type
#   - 赋值点双形态 —— assign（Reku::Types::Infer 已产 reveal 流，这里接）
#
# v2 裁剪（宁漏勿误）：
#   - no-method：**已实现**（2026-12-15，检查点 6）——sub 调用名部分
#     因编译器全覆盖 + use 链不可知（语料 4101 条误报）删除；方法存在性
#     三道防线（类型推不出放行 / CORE .can 权威 / 非 CORE 须在已知域 =
#     本文件 class ∪ stubs 模块，测试文件与 RakuAST 基类放行，父类链
#     CORE 权威）；
#   - multi-no-match：候选静态解析推 Phase 3（Stubs 提供跨文件签名后）
#
# 三档严格度：默认（岛内）/ --strict（岛内推断传播）/ --strict-all
# baseline 棘轮：存量豁免、只拦新增（错误码+行内容指纹）。
# =============================================================================

unit module Reku::Check;

# --- no-method 助手：CORE 方法面探测（运行时查、静态消费） ------------------
# sub 调用名检查已删（2026-12-15 语料实测 4101 条误报）：typo sub 由
# Raku 编译器拦（Undeclared routine → parse 层），use 链模块的 sub
# （Test::is 等）静态不可知——能通过 parse 的 sub 调用必是编译器认可的。
# CORE 类型的方法面（权威）：Nil = 非 CORE 类型（交静态合集），
# Bool = 该类型上 .can 的结论。类型对象获取走 EVAL（标识符白名单 +
# 缓存——实测：CORE 顶层键没有嵌套类（IO::Path）、动态 ::() 不解析
# setting 类、type object 的 .defined 恒 False 用 ^name 判定）。
my %type-obj-cache;
sub resolve-type-obj(Str:D $name --> Mu) {
    return %type-obj-cache{$name} if %type-obj-cache{$name}:exists;
    # 注意不能用 `$obj // Any`——type object 的 .defined 恒 False 会被 //
    # 吞成 Any（Str 也会丢）。EVAL 失败时 $obj 保持初值 Any。
    my $obj = Any;
    if $name ~~ /^ \w+ ['::' \w+]* $/ {
        try { $obj = EVAL $name; CATCH { default { Nil } } };
    }
    %type-obj-cache{$name} = $obj;
    %type-obj-cache{$name}
}

sub core-can(Str:D $type-name, Str:D $method) {
    my $t := resolve-type-obj($type-name);
    return Nil unless $t.defined || $t.^name eq $type-name;
    # 角色（role）的 .can 不权威：Callable 的实例可能是 Block/Routine，
    # 类型对象上 Callable.can('arity') = False 但实调成功（Duckula Arrow
    # 实测）——角色 → 未知（Nil）放行，判断交运行时。
    my $how := (try { $t.HOW.^name }) // '';
    return Nil if $how.contains('Role');
    # 编译单元里 `use` 的外部模块只留下 PackageHOW/ModuleHOW 占位（未真正
    # 加载），方法面不可知 → 未知放行（否则 .can 为空 → 误报 E-METHOD）。
    return Nil if $how eq 'Perl6::Metamodel::PackageHOW'
               || $how eq 'Perl6::Metamodel::ModuleHOW';
    my $ok;
    try { $ok = so $t.can($method); CATCH { default { Nil } } };
    $ok.defined ?? $ok.Bool !! Nil
}

#| 一条诊断：错误码 + 定位（1 基行列）+ 消息。
class Reku::Check::Diag {
    has Str:D $.code is required;  # E-ASSIGN / E-RET / E-ARG / W-STYLE…
    has Int:D $.line is required;  # 1 基
    has Int:D $.col is required;   # 1 基
    has Str:D $.message is required;

    #| baseline 指纹：code + 行内容（不含列——列会随编辑漂移）。
    method fingerprint(Str:D $line-text --> Str:D) {
        "$!code|$line-text"
    }

    method to-str(--> Str:D) { "$!line,$!col $!code  $!message" }
}

#| 严格度档位。
enum Reku::Check::Level <default strict strict-all>;

#| 检查器：源码 → Diag 列表。
class Reku::Check::Checker {
    has Str:D $.name is required;          # 文件名（诊断前缀）
    has Reku::Check::Level:D $.level = Reku::Check::Level::default;
    has Reku::Parsed:D $.parsed is required;
    has Reku::Types::Infer:D $.infer is required;
    #| 依赖模块 API 面（Stubs 产；v1 空表 = 单文件模式）。
    has @.stub-apis;
    has Reku::Check::Diag:D @.diags;

    submethod TWEAK(--> Nil) {
        self!check-assignments;
        self!check-returns;
        self!check-args;
        self!check-methods;
        self!check-container-calls;
        self!check-strict-all;
    }

    method !line-of(RakuAST::Node:D $n --> Int:D) {
        my $o = $n.origin;
        ($o.defined && $o.from.defined) ?? $!parsed.line-of($o.from) !! 0
    }

    method !col-of(RakuAST::Node:D $n --> Int:D) {
        my $o = $n.origin;
        ($o.defined && $o.from.defined) ?? $!parsed.column-of($o.from) !! 0
    }

    method !diag(Str:D $code, RakuAST::Node:D $n, Str:D $msg --> Nil) {
        @!diags.push: Reku::Check::Diag.new(
          :$code, :line(self!line-of($n) + 1), :col(self!col-of($n) + 1),
          :message($msg));
    }

    # --- 检查点 1：assign（接 Infer 的不兼容赋值 reveal） -------------------
    method !check-assignments(--> Nil) {
        for @($!infer.reveals) -> %r {
            next if %r<compat>;
            # 不兼容赋值 → E-ASSIGN。节点原文重建消息。
            @!diags.push: Reku::Check::Diag.new(
              :code<E-ASSIGN>, :line(%r<line>), :col(1),
              :message("值类型 {%r<value-type>} 可能不满足 {%r<name>} 的"
                     ~ "标注 {%r<type>}"));
        }
    }

    # --- 检查点 2：return-type（显式 return vs 返回标注） ------------------
    method !check-returns(--> Nil) {
        # 收集本文件例程返回标注
        my %ret-of;
        for @($!infer.symbols.subs) -> $s {
            %ret-of{$s.name} = $s.return-type if $s.return-type.defined;
        }
        return unless %ret-of;
        # 遍历 return 调用（return X 是 Call::Name，name='return'——实测）
        my %seen;
        walk($!parsed.ast, %seen);

        sub walk(RakuAST::Node:D $n, %seen --> Nil) {
            return if %seen{$n.WHICH}++;
            if $n ~~ RakuAST::Call::Name {
                my $fname;
                try { $fname = $n.name.canonicalize; CATCH { default { Nil } } };
                if $fname eq 'return' {
                    self!check-return-in-context($n, %ret-of);
                }
            }
            $n.visit-children(-> $c {
                walk($c, %seen) if $c.defined && $c ~~ RakuAST::Node
            }) if $n.^find_method('visit-children');
        }
    }

    # return 节点 → 所属例程（向上找最近的 Sub 祖先——用 origin 行号对齐）
    method !check-return-in-context(RakuAST::Call::Name $n, %ret-of --> Nil) {
        # return 的值表达式 = ArgList 子节点；多值返回（return a, b）无法用单值
        # 类型比对，放行（Rakuish Search return False, $rel 实测误报）。
        my $args := $n.args;
        return unless $args.defined;
        my @arg-nodes;
        $args.visit-children(-> $c {
            @arg-nodes.push($c) if $c ~~ RakuAST::Node;
        });
        return unless @arg-nodes.elems == 1;
        my $first = @arg-nodes[0];
        return unless $first.defined;
        my $rt = $!infer.infer-expr-public($first);
        return unless $rt.defined;
        # 所属例程：找包含该 return 的 Sub（origin 区间覆盖）。
        # origin 可能是 type object（Expr.rakumod 实测子进程崩）——Nil 安全
        my $n-origin = $n.origin;
        return unless $n-origin.defined && $n-origin.from.defined;
        my $ret-pos = $n-origin.from;
        my $sub-name;
        my $best-span;
        my $best-closure = False;
        for $!parsed.nodes -> $sn {
            next unless $sn ~~ RakuAST::Sub | RakuAST::PointyBlock;
            my $so = $sn.origin;
            next unless $so.defined && $so.from.defined;
            if $so.from <= $ret-pos < $so.to {
                # 取区间最小的（最近/最内层例程）——嵌套 sub 时父 Sub 也在
                # 区间内，首个命中会张冠李戴（Rakuish CLI page-result 实测）。
                my $span = $so.to - $so.from;
                next if $best-span.defined && $span >= $best-span;
                if $sn ~~ RakuAST::PointyBlock {
                    # 箭头闭包（`-> ... --> Buf { return … }`）是独立返回边界，
                    # 不能归到外层 Sub（Rakuish Arrow ipc-column-kinds-file 误报）
                    $best-closure = True;
                    $sub-name = Nil;
                    $best-span = $span;
                    next;
                }
                $best-closure = False;
                my $name;
                try { $name = $sn.name.canonicalize; CATCH { default { Nil } } };
                if $name.defined {
                    $sub-name = $name;
                    $best-span = $span;
                }
            }
        }
        return if $best-closure;
        return unless $sub-name.defined;
        my $declared := %ret-of{"&$sub-name"} // %ret-of{$sub-name};
        return unless $declared.defined;
        my $ok = $rt.accepts($declared, $!infer.symbols.subsets);
        unless $ok {
            my $msg = "返回类型 {$rt.gist-str} 可能不满足子例程 &$sub-name 的"
                    ~ "标注 {$declared.gist-str}";
            self!diag('E-RET', $n, $msg);
        }
    }

    # --- 检查点 3：arg-type（无标注变量 → 有标注参数，含跨文件 stubs） -----
    method !check-args(--> Nil) {
        # 本文件例程签名：multi 组 → 每个成员一个候选（此前 tail 只留最后一个
        # 候选，multi 调用必误报——Duckula plan-query 实测）。
        my %local-cands;   # "&f" => List of %(params => List-of-T, named => List-of-Bool)
        for @($!infer.symbols.subs) -> $s {
            %local-cands{$s.name}.push: %(
                params => $s.param-types.List,
                named  => $s.param-named.List,
            );
        }
        # 跨文件：stubs 的公开签名（multi 组 → 候选集；类型名字符串 → T）
        my %stub-cands;
        for @!stub-apis -> $api {
            for $api.sig-list -> $s {
                if $s.is-multi {
                    for $s.multi-candidates -> %c {
                        %stub-cands{$s.name}.push: %( params => %c<params>.map(-> $tname {
                            $tname.defined
                              ?? Reku::Types::T.simple($tname) !! Nil
                        }).List );
                    }
                } else {
                    %stub-cands{$s.name}.push: %( params => $s.param-list.map(-> $tname {
                        $tname.defined
                          ?? Reku::Types::T.simple($tname) !! Nil
                    }).List );
                }
            }
        }
        my %seen;
        self!walk-args($!parsed.ast, %seen, %local-cands, %stub-cands);
    }

    method !walk-args(
        RakuAST::Node:D $n,
        %seen,
        %local-cands,
        %stub-cands,
        --> Nil
    ) {
        return if %seen{$n.WHICH}++;
        if $n ~~ RakuAST::Call::Name {
            my $fname;
            try { $fname = $n.name.canonicalize; CATCH { default { Nil } } };
            my $local = $fname.defined && (%local-cands{"&$fname"}:exists);
            # 跨文件：限定调用（Demo::pub）→ 按末段名查 stubs（v1 不验模块
            # 前缀——前缀验证等 use 语句解析，宁漏勿误先按名查）
            my $short = $fname.defined ?? $fname.split('::').tail !! '';
            my $known-cross = $short ne '' && (%stub-cands{$short}:exists);
            my $cross = $known-cross;
            if $fname.defined && $fname ne 'return' && ($local || $cross) {
                my @cands = $local ?? @(%local-cands{"&$fname"})
                                   !! @(%stub-cands{$short});
                my $where = $local ?? "&$fname（本文件）" !! "&$short（依赖模块）";
                # 逐个位置实参：Call::Name.args 是 ArgList
                my @actual;
                my $args := $n.args;
                if $args.defined {
                    $args.visit-children(-> $c {
                        @actual.push($c) if $c ~~ RakuAST::Node
                    });
                }
                for @actual.kv -> $i, $arg {
                    my $at := $!infer.infer-expr-public($arg);
                    next unless $at.defined;              # 推不出 → 放行
                    if @cands.elems > 1 {
                        # multi：任一候选的该位置标注被满足即通过（宁漏勿误：
                        # 候选全部标注可判且全不满足才报）
                        my $any-ok = False;
                        my $all-judged = True;
                        for @cands -> %cand {
                            my @cand-params = %cand<params>.List;
                            my @cand-named = @(%cand<named> // ());
                            # 位置实参只对照位置参数（跳过具名参数）
                            my @pos-idx = (^@cand-params.elems).grep(
                                { !(@cand-named[$_] // False) });
                            if $i >= @pos-idx.elems {
                                # 候选没有第 i+1 个位置参数 → 不因此定罪
                                $all-judged = False;
                                last;
                            }
                            my $pt = @cand-params[@pos-idx[$i]];
                            unless $pt.defined {
                                $all-judged = False;      # 某候选该位无标注 → 放行
                                last;
                            }
                            if $at.accepts($pt, $!infer.symbols.subsets) {
                                $any-ok = True;
                            }
                        }
                        unless $any-ok || !$all-judged {
                            self!diag('E-ARG', $n,
                              "实参 {$at.gist-str} 可能不满足 $where 的任一"
                            ~ "multi 候选（第 {$i + 1} 参数）");
                        }
                    } else {
                        my @ptypes = @cands[0]<params>.List;
                        my @named = @(@cands[0]<named> // ());
                        my @pos-idx = (^@ptypes.elems).grep(
                            { !(@named[$_] // False) });
                        last if $i >= @pos-idx.elems;
                        my $pt = @ptypes[@pos-idx[$i]];
                        next unless $pt.defined;              # 参数无标注 → 跳过
                        my $ok = $at.accepts($pt, $!infer.symbols.subsets);
                        unless $ok {
                            self!diag('E-ARG', $n,
                              "实参 {$at.gist-str} 可能不满足 $where 第"
                            ~ "{$i + 1} 参数标注 {$pt.gist-str}");
                        }
                    }
                }
            }
        }
        $n.visit-children(-> $c {
            self!walk-args($c, %seen, %local-cands, %stub-cands)
              if $c.defined && $c ~~ RakuAST::Node
        }) if $n.^find_method('visit-children');
    }

    # --- 检查点 6：no-method（方法存在性，DESIGN 五检查点收齐） -------------
    # sub 调用名部分已删（见文件头：编译器拦 typo、use 链不可知、语料
    # 4101 条误报）。方法存在性的宁漏勿误三道防线：
    #   ① 接收者类型推不出 → 放行；
    #   ② CORE 类型 → .can 权威（EVAL 类型对象，标识符白名单+缓存）；
    #   ③ 非 CORE 类型必须在「已知域」（本文件 class ∪ stubs 模块）才查
    #      静态方法面（本文件 .m ∪ stubs .m）——外部模块类型（DB::DuckDB
    #      等，语料实测）不在已知域 → 放行；继承外部父类的残余误报由
    #      语料零误报审计把关。
    method !check-methods(--> Nil) {
        my %known-meth;    # ".m"（本文件 + stubs 全合集）
        my %known-class;   # 本文件 class 名（已知域）
        my %known-module;  # stubs 模块名（已知域）
        for @($!infer.symbols.subs) -> $s {
            %known-meth{$s.name} = True if $s.name.starts-with('.');
        }
        # has 属性的生成 accessor（`.nullable` 等——不是 RakuAST::Method
        # 节点，收不进 SubSym；Dtype 实测 .nullable 报漏）。VarDeclaration
        # 的 name 形态是 "$.nullable" / "%.meta"——substr(1) 即 ".name"。
        for @($!infer.symbols.vars) -> $v {
            next unless $v.scope eq 'has';
            my $vn := $v.name;
            %known-meth{$vn.substr(1)} = True
              if $vn.chars > 1 && $vn.substr(1).starts-with('.');
        }
        for @($!infer.symbols.classes) -> $c {
            %known-class{$c} = True;
        }
        for @!stub-apis -> $api {
            %known-module{$api.module} = True;
            for $api.sig-list -> $s {
                %known-meth{$s.name} = True if $s.name.starts-with('.');
            }
        }
        # `use X::Name` 导出的短名可能遮蔽 CORE 类型（如 use Rakuish::Kernel
        # 导出 Kernel，EVAL 'Kernel' 却命中内建 Kernel）→ 这些名字的 CORE
        # 方法面不可信，放行。
        my %imported-basename;
        for $!parsed.nodes -> $n {
            next unless $n ~~ RakuAST::Statement::Use;
            my $mn;
            try { $mn = $n.module-name.canonicalize; CATCH { default { Nil } } };
            %imported-basename{$mn.split('::').tail} = True
              if $mn.defined && $mn.chars;
        }
        my %seen;
        self!walk-methods($!parsed.ast, %seen,
                          %known-meth, %known-class, %known-module,
                          %imported-basename);
    }

    method !walk-methods(RakuAST::Node:D $n, %seen,
                         %known-meth, %known-class, %known-module,
                         %imported-basename --> Nil) {
        return if %seen{$n.WHICH}++;
        # 测试文件（.t/.rakutest/xt）的 mock/stub/role 模式天然跨文件
        #（`class Matcher does SomeRole {}` 空壳 + 方法由别处 role 混入，
        # 语料实测 65 条误报）——已知域方法检查只对源码生效；CORE 权威
        # 检查（.nosuchmethod typo）测试里仍保留。
        my $is-test := $!name.ends-with('.t') || $!name.ends-with('.rakutest');
        if $n ~~ RakuAST::ApplyPostfix {
            my $p = $n.postfix;
            if $p.^name eq 'RakuAST::Call::Method' {
                my $mname;
                try { $mname = $p.name.canonicalize; CATCH { default { Nil } } };
                if $mname.defined {
                    # 接收者 = operand 直接 infer（不沿链下钻——实测坑：
                    # `$proc.stdout.tap` 下钻到 $proc 会张冠李戴，接收者
                    # 其实是 .stdout 返回的 Supply；.new 链 infer 能推，
                    # 其余方法链返回 Nil 自然放行 = 宁漏勿误）
                    my $base := $n.operand;
                    my $rt = $!infer.infer-expr-public($base);
                    if $rt.defined && !$rt.is-unknown && $rt.name.defined {
                        my $tname := $rt.name;
                        if $tname.starts-with('RakuAST::') {
                            # A：RakuAST 基类的 .can 查不到子类方法（基类
                            # 未声明子类方法），层级上不可判 → 放行
                        } else {
                            my $auth := core-can($tname, $mname);
                            my $in-static = %known-meth{".$mname"}:exists;
                            if $auth.defined {
                                # ② CORE 类型：.can 权威
                                unless $auth {
                                    # 同名导入别名遮蔽 CORE 时名称不可信 → 放行
                                    my $shadowed = (! $tname.contains('::'))
                                        && (%imported-basename{$tname}:exists);
                                    unless $shadowed {
                                        self!diag('E-METHOD', $n,
                                          "类型 {$tname} 上无方法 .{$mname}（no-method）");
                                    }
                                }
                            } else {
                                #（:exists 不能跟 ||——adverb 吃中缀，分步判）
                                my $in-domain = %known-class{$tname}:exists;
                                $in-domain = True if %known-module{$tname}:exists;
                                # ③ 已知域内类型：静态方法面没有 → 查父类链；
                                #    外部模块类型（不在已知域）→ 放行
                                if $in-domain && !$in-static && !$is-test {
                                    # 隐式父类 Mu 兜底（Raku 所有类 is Mu——
                                    # Mu.can('clone') 实测 True，无 is 的 class
                                    # 的继承方法面靠它）
                                    my $parent := $!infer.symbols.class-parent{$tname} // 'Mu';
                                    my $pass = False;
                                    # B：父类方法面——CORE 父类 .can 权威；
                                    # 非 CORE 父类（外部/跨文件）不可知 → 放行
                                    my $pa := core-can($parent, $mname);
                                    $pass = True unless $pa.defined && !$pa;
                                    unless $pass {
                                        self!diag('E-METHOD', $n,
                                          "对象方法 .{$mname} 不在已知方法面"
                                          ~ "（本文件+依赖模块，类型 {$tname}）（no-method）");
                                    }
                                }
                            }
                        } # end A: RakuAST 基类放行
                    }
                }
            }
        }
        $n.visit-children(-> $c {
            self!walk-methods($c, %seen, %known-meth, %known-class,
                              %known-module, %imported-basename)
              if $c.defined && $c ~~ RakuAST::Node
        }) if $n.^find_method('visit-children');
    }

    # --- 检查点 7：container-elem（容器改写入参 vs 元素标注） --------------
    # `my Int @a; @a.push("s")` / `my Array[Int] $a; $a.push("s")` → E-ARG。
    # 只查直接变量接收者（复杂表达式推不出 → 放行，宁漏勿误）。
    method !check-container-calls(--> Nil) {
        my %seen;
        self!walk-container($!parsed.ast, %seen);
    }

    method !walk-container(RakuAST::Node:D $n, %seen --> Nil) {
        return if %seen{$n.WHICH}++;
        if $n ~~ RakuAST::ApplyPostfix {
            my $p = $n.postfix;
            if $p.^name eq 'RakuAST::Call::Method' {
                my $mname;
                try { $mname = $p.name.canonicalize; CATCH { default { Nil } } };
                if $mname.defined
                   && $mname (elem) <push append unshift prepend> {
                    my $recv = $n.operand;
                    if $recv ~~ RakuAST::Var::Lexical {
                        my $sym := $!infer.symbols.var($recv.name);
                        if $sym.defined && $sym.type.defined {
                            my $et := Reku::Types::container-elem(
                              $sym.type, $recv.name);
                            if $et.defined && !$et.is-unknown {
                                my @args;
                                my $al := try { $p.args };
                                if $al.defined {
                                    $al.visit-children(-> $c {
                                        @args.push($c) if $c ~~ RakuAST::Node
                                    });
                                }
                                for @args -> $arg {
                                    my $at := $!infer.infer-expr-public($arg);
                                    next unless $at.defined && !$at.is-unknown;
                                    unless $at.accepts($et, $!infer.symbols.subsets) {
                                        self!diag('E-ARG', $arg,
                                          "实参 {$at.gist-str} 可能不满足 {$recv.name}"
                                        ~ " 的元素标注 {$et.gist-str}（.{$mname}）");
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        $n.visit-children(-> $c {
            self!walk-container($c, %seen)
              if $c.defined && $c ~~ RakuAST::Node
        }) if $n.^find_method('visit-children');
    }

    # --- 检查点 5：strict-all（公开 API 未标注 → W-STRICT 提示） -----------
    # 完整语义（收口）：只查公开（SubSym.is-public = our / is export /
    # 非 my method）；逐项判定——任一参数或返回缺标注即报，消息指认具体
    # 缺哪（参数名）；按 line 对齐节点（SubSym.line 与 !line-of 同源
    # 0-based，multi 同名也定位准）。
    method !check-strict-all(--> Nil) {
        return unless $!level === Reku::Check::Level::strict-all;
        for @($!infer.symbols.subs) -> $s {
            next unless $s.is-public;
            my @missing;                       # 缺标注的参数（名或序号）
            for $s.param-types.kv -> $i, $t {
                next if $t.defined;
                my $pn = $s.param-names[$i];
                @missing.push($pn.defined ?? $pn !! "第{$i + 1}位");
            }
            my $no-ret := !$s.return-type.defined;
            next unless @missing || $no-ret;
            my @bits;
            @bits.push: "参数 {@missing.join('、')} 未标注" if @missing;
            @bits.push: '返回未标注' if $no-ret;
            for $!parsed.nodes -> $n {
                next unless $n ~~ RakuAST::Sub | RakuAST::Method;
                next unless self!line-of($n) == $s.line;
                self!diag('W-STRICT', $n,
                  "公开例程 {$s.name} {@bits.join('；')}（strict-all）");
                last;
            }
        }
    }

    #| 去掉被 `# reku: ignore` 抑制的诊断（%map 来自 Reku::Suppress::ignore-map）。
    method drop-ignored(%map --> Nil) {
        @!diags = @!diags.grep(-> $d {
            !Reku::Suppress::ignored(%map, $d.line, $d.code)
        }).List;
    }

    #| 诊断列表（字符串形态，file:line,col code message）。
    method report(--> List) {
        @!diags.map(-> $d { "$.name:{$d.line},{$d.col} {$d.code}  {$d.message}" }).List
    }
}

#| 便捷入口：源码 → 检查器对象。
our sub check(Str:D $text, Str:D :$name = '<input>',
              Reku::Check::Level:D :$level = Reku::Check::Level::default,
              List :$stubs = ()              # Reku::Stubs::ModuleAPI 列表
              --> Reku::Check::Checker:D) is export {
    my $p = Reku::Parse::parse($text, :$name);
    my $inf = Reku::Types::Infer.new(:parsed($p),
      :strict-infer($level !=== Reku::Check::Level::default));
    my $ch = Reku::Check::Checker.new(:parsed($p), :infer($inf), :$name, :$level,
      :stub-apis($stubs.List));
    # `# reku: ignore` 抑制（行尾 / 独占一行抑制下一行；可带 [E-ASSIGN, …]）。
    my %ig := Reku::Suppress::ignore-map($text);
    $ch.drop-ignored(%ig) if %ig;
    $ch
}

#| 便捷入口：源码 → report 行列表。
our sub report(Str:D $text, Str:D :$name = '<input>',
               Reku::Check::Level:D :$level = Reku::Check::Level::default,
               List :$stubs = () --> List) is export {
    check($text, :$name, :$level, :$stubs).report
}
