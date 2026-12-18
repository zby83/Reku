use nqp;

# =============================================================================
# Reku::AST::Schema —— rakuast-json-1 的稳定子集与字段投影表。
#
# 设计原则（见 docs/AST-TOOLING-ROADMAP.md）：
#   - S（stable）节点保证字段名与语义；P（provisional）可增删；
#     I（unsupported）只保证 id/type/parent/children/range，不输出 fields。
#   - 字段只做“有损结构视图”的原始值投影（标量/字符串/布尔），
#     不序列化运行期对象、闭包、MOP 句柄。
#   - RakuAST 节点 API 随 Rakudo 版本演进：所有字段读取都经 safe-get，
#     缺方法/抛异常一律降级为缺省，不中断整棵树导出。
# =============================================================================
unit module Reku::AST::Schema;

our constant SCHEMA-VERSION is export = 'rakuast-json-1';

# 精确匹配的 S 级节点（容器/声明/表达式骨架）。
my %STABLE-EXACT = (
    'RakuAST::CompUnit'                  => True,
    'RakuAST::Block'                     => True,
    'RakuAST::Blockoid'                  => True,
    'RakuAST::StatementList'             => True,
    'RakuAST::Statement::Expression'     => True,
    'RakuAST::Statement::For'            => True,
    'RakuAST::StatementModifier::If'     => True,
    'RakuAST::PointyBlock'               => True,
    'RakuAST::VarDeclaration::Simple'    => True,
    'RakuAST::Initializer::Assign'       => True,
    'RakuAST::Initializer::Bind'         => True,
    'RakuAST::ApplyInfix'                => True,
    'RakuAST::Infix'                     => True,
    'RakuAST::Assignment'                => True,
    'RakuAST::ArgList'                   => True,
    'RakuAST::QuotedString'              => True,
    'RakuAST::Name'                      => True,
    'RakuAST::Var::Lexical'              => True,
    'RakuAST::Sub'                       => True,
    'RakuAST::Method'                    => True,
    'RakuAST::Submethod'                 => True,
    'RakuAST::Class'                     => True,
    'RakuAST::Module'                    => True,
    'RakuAST::Package'                   => True,
    'RakuAST::Role'                      => True,
    'RakuAST::Signature'                 => True,
    'RakuAST::Parameter'                 => True,
    'RakuAST::ParameterTarget::Var'      => True,
    'RakuAST::Type::Simple'              => True,
    'RakuAST::Type::Setting'             => True,
);

# 已识别但字段语义尚未冻结的 P 级节点：输出 stability=provisional，fields 可为空。
my @PROVISIONAL-EXACT = <
    RakuAST::ApplyPostfix
    RakuAST::ApplyPrefix
    RakuAST::SemiList
    RakuAST::ApplyListInfix
    RakuAST::Var::Attribute::Public
    RakuAST::Term::Self
>;

my %PROVISIONAL-EXACT = @PROVISIONAL-EXACT.map(-> $t { $t => True });

#| 节点稳定性级别：stable | provisional | unsupported。
our sub node-stability(Str:D $type --> Str:D) is export {
    return 'stable' if %STABLE-EXACT{$type};
    return 'provisional' if %PROVISIONAL-EXACT{$type};
    given $type {
        when /^ 'RakuAST::Call::Name' / { return 'stable' }
        when /^ 'RakuAST::Call::Method' / { return 'stable' }
        when /^ 'RakuAST::' (Int|Rat|Num|Str|Bool) 'Literal' $/ { return 'stable' }
    }
    'unsupported';
}

#| 安全调用：方法不存在/返回未定义值/抛异常 → Nil。
sub safe-get($obj, Str:D $method) {
    return Nil unless $obj.defined;
    return Nil unless $obj.can($method);
    my $v := try { $obj."$method"() };
    $v.defined ?? $v !! Nil;
}

#| 规范名：Str 直接用；RakuAST::Name 等用 .canonicalize()；否则空串。
our sub canonical-name($v --> Str:D) is export {
    return '' unless $v.defined;
    return $v if $v ~~ Str;
    my $c := safe-get($v, 'canonicalize');
    return $c.Str if $c.defined;
    ''
}

#| 类型节点 → 可读类型名（如 RakuAST::Type::Simple(Int) → "Int"）。
our sub type-name($type-node --> Str:D) is export {
    return '' unless $type-node.defined;
    my $nm := safe-get($type-node, 'name');
    return '' unless $nm.defined;
    return $nm if $nm ~~ Str;
    canonical-name($nm)
}

#| 投影为 JSON 安全的标量；不支持的对象值一律丢弃（不序列化运行期对象）。
sub json-scalar($v) {
    return Nil unless $v.defined;
    given $v {
        when Bool | Int | Str { return $v }
        when Rat { return $v.Num }
        when Num {
            return $v.isNaN || $v.isInf ?? $v.Str !! $v;
        }
        default { return Nil }
    }
}

#| 按节点类型投影稳定字段；未知/无投影返回空 Hash（不猜测）。
our sub fields-for($node --> Hash) is export {
    my Str $type = $node.^name;
    my %f;

    given $type {
        when /^ 'RakuAST::' (Int|Rat|Num) 'Literal' $/ {
            my $v := safe-get($node, 'value');
            my $js := json-scalar($v);
            %f<value> = $js if $js.defined;
        }
        when 'RakuAST::StrLiteral' {
            my $v := safe-get($node, 'value');
            my $js := json-scalar($v);
            %f<value> = $js if $js.defined;
        }
        when 'RakuAST::Name' {
            my $nm := canonical-name($node);
            %f<name> = $nm if $nm.chars;
        }
        when 'RakuAST::Type::Simple' | 'RakuAST::Type::Setting' {
            my $nm := type-name($node);
            %f<name> = $nm if $nm.chars;
        }
        when 'RakuAST::Var::Lexical' {
            my $v := safe-get($node, 'name');
            %f<name> = $v.Str if $v.defined;
        }
        when 'RakuAST::VarDeclaration::Simple' {
            for <scope sigil twigil> -> $k {
                my $v := safe-get($node, $k);
                %f{$k} = $v.Str if $v.defined;
            }
            my $n := safe-get($node, 'name');
            %f<name> = $n.Str if $n.defined;
            my $t := safe-get($node, 'type');
            if $t.defined {
                my $tn := type-name($t);
                %f<type> = $tn if $tn.chars;
            }
            my $i := safe-get($node, 'initializer');
            %f<has-initializer> = $i.defined ?? True !! False;
        }
        when 'RakuAST::Infix' | 'RakuAST::Assignment' {
            my $op := safe-get($node, 'operator');
            %f<operator> = $op.Str if $op.defined;
        }
        when 'RakuAST::ApplyInfix' {
            my $op-node := safe-get($node, 'infix') // safe-get($node, 'operator');
            if $op-node.defined {
                my $op := safe-get($op-node, 'operator');
                %f<operator> = $op.Str if $op.defined;
            }
        }
        when /^ 'RakuAST::Call::' / {
            my $v := safe-get($node, 'name');
            my $nm := canonical-name($v);
            %f<name> = $nm if $nm.chars;
        }
        when 'RakuAST::QuotedString' {
            my $segs := safe-get($node, 'segments');
            %f<segments> = $segs.elems if $segs.defined && $segs.can('elems');
        }
        when 'RakuAST::Sub' | 'RakuAST::Method' | 'RakuAST::Submethod' {
            my $n := safe-get($node, 'name');
            my $nm := canonical-name($n);
            %f<name> = $nm if $nm.chars;
            my $s := safe-get($node, 'scope');
            %f<scope> = $s.Str if $s.defined;
        }
        when 'RakuAST::Class' | 'RakuAST::Module' | 'RakuAST::Package' | 'RakuAST::Role' {
            my $n := safe-get($node, 'name');
            my $nm := canonical-name($n);
            %f<name> = $nm if $nm.chars;
            my $s := safe-get($node, 'scope');
            %f<scope> = $s.Str if $s.defined;
        }
        when 'RakuAST::Parameter' {
            my $t := safe-get($node, 'type');
            if $t.defined {
                my $tn := type-name($t);
                %f<type> = $tn if $tn.chars;
            }
            my $d := safe-get($node, 'default');
            %f<has-default> = $d.defined ?? True !! False;
        }
    }

    %f;
}
