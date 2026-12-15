use experimental :rakuast;
use JSON::Fast;
use Reku::Parse;
use Reku::Types;

# =============================================================================
# Reku::Stubs —— 依赖模块 API 签名提取 + typecache（DESIGN §4.5）。
#
# 跨文件类型流的 v1 载体：解析依赖模块源码 AST → 公开 API 签名表 →
# .typecache.json（hash 未变直接用缓存，跨文件检查不重解析依赖）。
#
# 缓存键 = 模块名；值 = { sha256(源码文本), signature 集 }。
# hash 未变 → 直接复用签名（二跑显著快于首跑的来源）。
#
# 签名提取口径（phase3 探针实测）：
#   - 公开 API = our/unit 作用域的 sub + proto/multi 组 + 类的 has 方法
#   - multi 组：同名 multi Sub 收集成组，proto（体含 OnlyStar）为组头；
#     单候选同名的 multi 组不设组头（保守：宁漏勿误）
#   - 参数类型：Type::Setting("Any") = 未标注 → nil；其余 canonicalize
#   - returns：sub.traits 的 Trait::Returns（sig.returns 编译期 Nil）
# =============================================================================

unit module Reku::Stubs;

#| 一个公开例程签名：参数类型表（元素 = 类型名字符串或 Nil）+ 返回标注。
class Reku::Stubs::Sig {
    has Str:D $.name is required;            # "g" / "pub" / ".m"（方法带.）
    #| 位置参数类型名（元素 Str | Nil）。属性名带 -list 防 @ 摊平坑。
    has @.param-list;
    has Str $.returns;                       # Nil = 未标
    #| multi 组：候选签名集，非 multi 则空。
    has @.multi-candidates;
    has Bool:D $.is-multi = False;
}

#| 一个模块的公开 API 面（typecache 值）。
class Reku::Stubs::ModuleAPI {
    has Str:D $.module is required;          # "Foo::Bar"
    has Str:D $.source-hash is required;     # 源码 sha256
    has @.sig-list;
    #| 提取耗时（秒，缓存命中验证用）。
    has Numeric $.elapsed = 0;
}

#| 缓存仓库：磁盘 JSON + 内存层。
class Reku::Stubs::TypeCache {
    has IO::Path:D $.path is required;       # .typecache.json 路径
    has %!store;                             # module => %( :sha256, :sigs )

    submethod TWEAK(--> Nil) {
        if $.path.e {
            my $json = slurp($.path);
            if $json.defined && $json.chars {
                # G2 坑：try{末表达式;CATCH} sink 丢值，必须赋值形
                my $data;
                try { $data = from-json($json); CATCH { default { Nil } } };
                if $data.defined && $data ~~ Hash && $data.elems {
                    %!store = $data.Hash;
                }
            }
        }
    }

    method get(Str:D $module) { %!store{$module} }

    method put(Str:D $module, Str:D $sha, @sigs --> Nil) {
        %!store{$module} = %(:sha256($sha), :sigs(@sigs.List));
    }

    method save(--> Nil) {
        # 手写序列化（全局 to-json 已弃用；v1 无外部 JSON 依赖）
        my $parts = %!store.kv.map(-> $mod, %entry {
            my $sig-json = %entry<sigs>.map(-> %s {
                self!sig-json(%s)
            }).join(',');
            '"' ~ $mod ~ '":{"sha256":'
              ~ self!json-str(%entry<sha256>)
              ~ ',"sigs":[' ~ $sig-json ~ ']}'
        }).join(',');
        spurt($.path, '{' ~ $parts ~ '}');
    }

    method !json-str($v --> Str:D) {
        $v.defined
          ?? '"' ~ $v.subst('\\', '\\\\', :g).subst('"', '\"', :g) ~ '"'
          !! 'null'
    }

    method !sig-json(%s --> Str:D) {
        my $params = %s<params>.map(-> $p { self!json-str($p) }).join(',');
        my $mc = %s<multi-candidates>.map(-> %c {
            my $cp = %c<params>.map(-> $p { self!json-str($p) }).join(',');
            '{"params":[' ~ $cp ~ '],"returns":'
              ~ self!json-str(%c<returns>) ~ '}'
        }).join(',');
        '{"name":' ~ self!json-str(%s<name>)
          ~ ',"params":[' ~ $params ~ ']'
          ~ ',"returns":' ~ self!json-str(%s<returns>)
          ~ ',"is-multi":' ~ ((%s<is-multi> ?? 'true' !! 'false'))
          ~ ',"multi-candidates":[' ~ $mc ~ ']}'
    }

    method elems(--> Int:D) { %!store.elems }
}

#| 陈旧性指纹：chars + codepoint 和（无 Digest 依赖；防「改了源码还用旧
#| 签名」足够——任何编辑几乎必然改变其一；sha256 非目标，MoarVM 无该 op）。
sub text-sha256(Str:D $text --> Str:D) {
    my $sum = $text.ords.sum;
    "fingerprint:{$text.chars}:{$sum}"
}

#| 从解析好的源码提取公开 API 签名（单模块，不做缓存）。
our sub extract(Str:D $text, Str:D :$module = '<anon>' --> Reku::Stubs::ModuleAPI:D) is export {
    my $start = now;
    my $p = Reku::Parse::parse($text, :name($module));
    my $inf = Reku::Types::Infer.new(:parsed($p));
    my %subs;     # name => [@candidates]
    # 遍历 AST：our/unit sub + proto/multi + method
    walk($p.ast);

    sub walk(RakuAST::Node:D $n --> Nil) {
        given $n {
            when RakuAST::Sub {
                my $name;
                try { $name = $n.name.canonicalize; CATCH { default { Nil } } };
                if $name.defined {
                    my @ptypes = $n.signature.parameters.map(-> $param {
                        my $t = $param.type;
                        $t ~~ RakuAST::Type::Setting
                          ?? Nil
                          !! ($t.can('name') ?? ($t.name.canonicalize // Nil) !! Nil)
                    }).List;
                    my $ret;
                    for $n.traits -> $tr {
                        if $tr ~~ RakuAST::Trait::Returns {
                            my $rt = $tr.type;
                            $ret = $rt.defined ?? ($rt.name.canonicalize // Nil) !! Nil;
                        }
                    }
                    # 组员登记（不分 scope——multi 组 my/our 混编是常态），
                    # 公开性在组装阶段按「组内任一 our/unit」判
                    %subs{$name} //= [];
                    %subs{$name}.push: %(:params(@ptypes), :$ret,
                        :scope($n.scope));
                }
            }
            when RakuAST::Method {
                # 类方法（scope=has）→ 公开 API（v1 不区分类名前缀）
                # G2 坑：try{expr;CATCH} 丢值 → $mname 恒 Nil（方法签名
                # 提取恒空、typecache 假阴性）——赋值进块内。
                my $mname;
                try { $mname = $n.name.canonicalize; CATCH { default { Nil } } };
                if $mname.defined {
                    my @ptypes = $n.signature.parameters.map(-> $param {
                        my $t = $param.type;
                        $t ~~ RakuAST::Type::Setting ?? Nil
                          !! ($t.can('name') ?? ($t.name.canonicalize // Nil) !! Nil)
                    }).List;
                    my $ret;
                    for $n.traits -> $tr {
                        if $tr ~~ RakuAST::Trait::Returns {
                            my $rt = $tr.type;
                            $ret = $rt.defined ?? ($rt.name.canonicalize // Nil) !! Nil;
                        }
                    }
                    # 方法名带 . 前缀区分于 sub
                    %subs{".$mname"} //= [];
                    %subs{".$mname"}.push: %(:params(@ptypes), :$ret);
                }
            }
        }
        $n.visit-children(-> $c { walk($c) if $c.defined && $c ~~ RakuAST::Node })
          if $n.^find_method('visit-children');
    }

    # 组装 Sig 列表：multi 分组（≥2 候选 → is-multi，proto 判定 v1 从略——
    # 保守口径：同名多候选即 multi 组）
    my @sigs;
    for %subs.sort(*.key) -> $kv {
        my $name = $kv.key;
        my @cands = @( $kv.value );
        # 公开性：组内任一 our/unit 候选（multi 组 my/our 混编是常态；
        # 纯 my 组 = lexical，不导出 → 丢弃）
        next unless @cands.grep({ ($_<scope> // '') eq any <our unit> });
        my @params = @cands[0]<params>.List;   # 单候选取首；multi 组另行
        my $ret = @cands[0]<ret>;
        my @mcands;
        my $multi = @cands > 1;
        if $multi {
            # proto 候选（(|) 签名 → 全 nil 参数）是组头不是候选签名——过滤，
            # 否则 nil 候选把整组检查放行（宁漏勿误失效）
            my @real = @cands.grep({
                so @($_<params>).grep({ $_.defined });
            });
            @mcands = @real.map(-> %c { %( :params(%c<params>.List), :returns(%c<ret>) ) }).List;
        }
        @sigs.push: Reku::Stubs::Sig.new(
          :$name, :param-list(@params), :returns($ret // Nil),
          :multi-candidates(@mcands.List),
          :is-multi($multi.Bool));
    }
    Reku::Stubs::ModuleAPI.new(
      :$module, :source-hash(text-sha256($text)), :sig-list(@sigs.List),
      :elapsed(now - $start))
}

#| 主入口：依赖模块名 → ModuleAPI（hash 未变直接用缓存）。
#| %resolver：module 名 → 源文件路径（调用方给发现规则）。
our sub cached(Str:D $module, Str:D $source-text,
               Reku::Stubs::TypeCache:D $cache --> Reku::Stubs::ModuleAPI:D) is export {
    my $sha = text-sha256($source-text);
    my $hit = $cache.get($module);
    my $hit-sha = $hit.defined ?? ($hit<sha256> // '') !! '';
    if $hit.defined && $hit-sha eq $sha {
        # 缓存命中：重建 Sig 对象（免解析）。属性名与 extract 组装一致
        # （param-list——@ 摊平坑，一律显式命名传 List）
        my @sigs = $hit<sigs>.map(-> %s {
            Reku::Stubs::Sig.new(
              :name(%s<name> // '?'),
              :param-list(%s<params>.List),
              :returns(%s<returns> // Nil),
              :is-multi((%s<is-multi> // False).Bool),
              :multi-candidates(%s<multi-candidates>.List))
        }).List;
        return Reku::Stubs::ModuleAPI.new(
          :$module, :source-hash($sha), :sig-list(@sigs), :elapsed(0));
    }
    my $api = extract($source-text, :$module);
    $cache.put($module, $sha, $api.sig-list.map(-> $s {
        %( :name($s.name), :params($s.param-list.List), :returns($s.returns // Nil),
           :is-multi($s.is-multi), :multi-candidates($s.multi-candidates.List) )
    }).List);
    $api
}
