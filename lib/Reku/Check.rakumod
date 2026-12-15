use experimental :rakuast;
use Reku::Parse;
use Reku::Types;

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
#   - no-method：v1 只报「本文件例程名不匹配的调用」（无跨文件）；
#     方法存在性查（.^can）不做——无类型上下文时误报率不可控，等 Stubs
#   - multi-no-match：候选静态解析推 Phase 3（Stubs 提供跨文件签名后）
#
# 三档严格度：默认（岛内）/ --strict（岛内推断传播）/ --strict-all
# baseline 棘轮：存量豁免、只拦新增（错误码+行内容指纹）。
# =============================================================================

unit module Reku::Check;

#| 一条诊断：错误码 + 定位（1 基行列）+ 消息。
class Reku::Check::Diag {
    has Str:D $.code is required;      # E-ASSIGN / E-RET / E-ARG / W-STYLE…
    has Int:D $.line is required;      # 1 基
    has Int:D $.col is required;       # 1 基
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
        # return 的值表达式 = ArgList 首子节点
        my $args = $n.args;
        return unless $args.defined;
        my $first;
        $args.visit-children(-> $c {
            if !$first.defined && $c ~~ RakuAST::Node { $first = $c }
        });
        return unless $first.defined;
        my $rt = $!infer.infer-expr-public($first);
        return unless $rt.defined;
        # 所属例程：找包含该 return 的 Sub（origin 区间覆盖）
        my $ret-pos = $n.origin.from;
        my $sub-name;
        for $!parsed.nodes -> $sn {
            next unless $sn ~~ RakuAST::Sub;
            my $so = $sn.origin;
            next unless $so.defined && $so.from.defined;
            if $so.from <= $ret-pos < $so.to {
                my $name;
                try { $name = $sn.name.canonicalize; CATCH { default { Nil } } };
                $sub-name = $name if $name.defined;
                last;
            }
        }
        return unless $sub-name.defined;
        my $declared = %ret-of{"&$sub-name"} // %ret-of{$sub-name};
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
        my %local-cands;   # "&f" => List of %(params => List-of-T)
        for @($!infer.symbols.subs) -> $s {
            %local-cands{$s.name}.push: %( params => $s.param-types.List );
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

    method !walk-args(RakuAST::Node:D $n, %seen, %local-cands, %stub-cands --> Nil) {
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
                my $args = $n.args;
                if $args.defined {
                    $args.visit-children(-> $c {
                        @actual.push($c) if $c ~~ RakuAST::Node
                    });
                }
                for @actual.kv -> $i, $arg {
                    my $at = $!infer.infer-expr-public($arg);
                    next unless $at.defined;              # 推不出 → 放行
                    if @cands.elems > 1 {
                        # multi：任一候选的该位置标注被满足即通过（宁漏勿误：
                        # 候选全部标注可判且全不满足才报）
                        my $any-ok = False;
                        my $all-judged = True;
                        for @cands -> %cand {
                            my @cand-params = %cand<params>.List;
                            last if $i >= @cand-params.elems;
                            my $pt = @cand-params[$i];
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
                        last if $i >= @ptypes.elems;
                        my $pt = @ptypes[$i];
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
    Reku::Check::Checker.new(:parsed($p), :infer($inf), :$name, :$level,
      :stub-apis($stubs.List))
}

#| 便捷入口：源码 → report 行列表。
our sub report(Str:D $text, Str:D :$name = '<input>',
               Reku::Check::Level:D :$level = Reku::Check::Level::default,
               List :$stubs = () --> List) is export {
    check($text, :$name, :$level, :$stubs).report
}
