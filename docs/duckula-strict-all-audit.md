# Duckula strict-all 真缺口清单（378 条 → 可操作）


## lib/Duckula/LazyFrame.rakumod（60 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 64 | `.group-derived` | @params | — |
| 120 | `.column` | — | ✓ |
| 125 | `.collect` | — | ✓ |
| 140 | `.arrow` | — | ✓ |
| 282 | `.filter` | @args, %extra | — |
| 289 | `.query` | @args, %extra | — |
| 298 | `.where` | $cond, $other, @args, %extra | — |
| 303 | `.mask` | $cond, $other, @args, %extra | — |
| 309 | `.map` | &fn | — |
| 314 | `.apply` | &fn | — |
| 318 | `.applymap` | &fn | — |
| 342 | `.index` | — | ✓ |
| 352 | `.iloc` | $rows | — |
| 394 | `.loc` | $value | — |
| 401 | `.loc` | $label | — |
| 409 | `.xs` | $value, $level | — |
| 433 | `.swaplevel` | $a, $b | — |
| 440 | `.droplevel` | $level | — |
| 447 | `.get-level-values` | $level | ✓ |
| 452 | `.set-index` | @cols, %extra | — |
| 467 | `.reset-index` | $level | — |
| 476 | `.reindex` | $fill | — |
| 478 | `.reindex` | @rows, $fill | — |
| 496 | `.select` | @cols, %extra | — |
| 573 | `.with-columns` | @exprs, %extra | — |
| 670 | `.group-by` | @keys, %extra | — |
| 687 | `.agg` | @aggs, %extra | — |
| 787 | `.concat` | @others, %extra | — |
| 832 | `.unique` | @subset, %extra | — |
| 861 | `.rename` | @maps, %extra | — |
| 882 | `.drop` | @cols, %extra | — |
| 897 | `.drop-nulls` | @subset, %extra | — |
| 907 | `.fill-nulls` | @subset, $value, %extra | — |
| 937 | `.cast` | @maps, %extra | — |
| 968 | `.astype` | @maps, %extra | — |
| 977 | `.clean` | $cast, $coalesce, $rename, $drop-cols, $drop-null, $dedup, %extra | — |
| 1031 | `.explode` | @cols, %extra | — |
| 1039 | `.unpivot` | @on, $index, %extra | — |
| 1059 | `.melt` | @on, $index, $id-vars, $value-vars, %extra | — |
| 1073 | `.pivot` | $on, $index, $values | — |
| 1107 | `.crosstab` | $index, $columns, $values, $normalize, $fill-value | — |
| 1135 | `.pivot-table` | $index, $columns, $values, $fill-value | — |
| 1170 | `.sample` | $frac | — |
| 1181 | `.corr` | $columns | — |
| 1184 | `.cov` | $columns | — |
| 1202 | `.skew` | $columns | — |
| 1209 | `.kurt` | $columns | — |
| 1217 | `.nlargest` | $columns | — |
| 1228 | `.nsmallest` | $columns | — |
| 1247 | `.join` | $right, $on | — |
| 1276 | `.merge-asof` | $right, $on, $by, $tolerance | — |
| 1303 | `.pipe` | &fn, @args, %kw | ✓ |
| 1306 | `.combine-first` | $right | — |
| 1351 | `.sql` | @args, %extra | — |
| 1387 | `.get-dummies` | @cols, $prefix, %extra | — |
| 1403 | `.cut` | $bins, $labels, %extra | — |
| 1442 | `.qcut` | $labels, %extra | — |
| 1465 | `.interpolate` | @cols, %extra | — |
| 1507 | `.assign` | @pairs, %named | — |
| 1526 | `.transpose` | — | ✓ |

## lib/Duckula/Frame.rakumod（56 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 248 | `.rows` | — | ✓ |
| 576 | `.sql` | @args, %named | — |
| 586 | `.derived` | $row-index-col | — |
| 677 | `.index` | — | ✓ |
| 690 | `.iloc` | $rows | — |
| 743 | `.loc` | $value | — |
| 751 | `.loc` | $label | — |
| 760 | `.xs` | $value, $level | — |
| 783 | `.swaplevel` | $a, $b | — |
| 791 | `.droplevel` | $level | — |
| 799 | `.get-level-values` | $level | ✓ |
| 808 | `.set-index` | @cols, %extra | — |
| 825 | `.reset-index` | $level | — |
| 840 | `.reindex` | $fill | — |
| 842 | `.reindex` | @rows, $fill | — |
| 863 | `.select` | @cols, %extra | — |
| 915 | `.filter` | @args, %extra | — |
| 1016 | `.with-columns` | @exprs, %extra | — |
| 1124 | `.group-by` | @keys, %extra | — |
| 1146 | `.agg` | @aggs, %extra | — |
| 1165 | `.join` | $on | — |
| 1185 | `.merge-asof` | $on, $by, $tolerance | — |
| 1204 | `.pipe` | &fn, @args, %kw | ✓ |
| 1260 | `.concat` | @others, %extra | — |
| 1298 | `.unique` | @subset, %extra | — |
| 1339 | `.rename` | @maps, %extra | — |
| 1365 | `.drop` | @cols, %extra | — |
| 1384 | `.drop-nulls` | @subset, %extra | — |
| 1411 | `.fill-nulls` | @subset, $value, %extra | — |
| 1457 | `.cast` | @maps, %extra | — |
| 1490 | `.astype` | @maps, %extra | — |
| 1510 | `.clean` | $cast, $coalesce, $rename, $drop-cols, $drop-null, $dedup, %extra | — |
| 1540 | `.explode` | @cols, %extra | — |
| 1559 | `.unpivot` | @on, $index, %extra | — |
| 1579 | `.melt` | @on, $index, $id-vars, $value-vars, %extra | — |
| 1603 | `.pivot` | $on, $index, $values | — |
| 1641 | `.crosstab` | $index, $columns, $values, $normalize, $fill-value | — |
| 1675 | `.pivot-table` | $index, $columns, $values, $fill-value | — |
| 1716 | `.sample` | $frac | — |
| 1724 | `.corr` | $columns | — |
| 1729 | `.cov` | $columns | — |
| 1747 | `.skew` | $columns | — |
| 1752 | `.kurt` | $columns | — |
| 1760 | `.nlargest` | $columns | — |
| 1768 | `.nsmallest` | $columns | — |
| 1807 | `.get-dummies` | @cols, $prefix, %extra | — |
| 1849 | `.cut` | $bins, $labels, %extra | — |
| 1883 | `.qcut` | $labels, %extra | — |
| 1955 | `.interpolate` | @cols, %extra | — |
| 2111 | `.assign` | @pairs, %named | — |
| 2308 | `.where` | $cond, $other, @args, %extra | — |
| 2314 | `.mask` | $cond, $other, @args, %extra | — |
| 2321 | `.query` | @args, %extra | — |
| 2328 | `.map` | &fn | — |
| 2344 | `.apply` | &fn | — |
| 2362 | `.applymap` | &fn | — |

## lib/Duckula/Accessor.rakumod（51 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 49 | `.upper` | — | ✓ |
| 50 | `.lower` | — | ✓ |
| 51 | `.length` | — | ✓ |
| 52 | `.reverse` | — | ✓ |
| 55 | `.strip` | — | ✓ |
| 56 | `.lstrip` | — | ✓ |
| 57 | `.rstrip` | — | ✓ |
| 60 | `.starts-with` | $prefix | ✓ |
| 61 | `.startswith` | $prefix | ✓ |
| 62 | `.ends-with` | $suffix | ✓ |
| 63 | `.endswith` | $suffix | ✓ |
| 64 | `.contains` | $needle | ✓ |
| 65 | `.matches` | $pattern | ✓ |
| 69 | `.replace` | $old, $new | ✓ |
| 74 | `.replace-regex` | $pattern, $new | ✓ |
| 80 | `.extract` | $pattern | ✓ |
| 87 | `.split` | $delim | ✓ |
| 88 | `.split-part` | $delim | ✓ |
| 96 | `.slice` | — | ✓ |
| 108 | `.pad` | — | ✓ |
| 116 | `.zfill` | — | ✓ |
| 122 | `.repeat` | — | ✓ |
| 138 | `.year` | — | ✓ |
| 139 | `.month` | — | ✓ |
| 140 | `.day` | — | ✓ |
| 141 | `.hour` | — | ✓ |
| 142 | `.minute` | — | ✓ |
| 143 | `.second` | — | ✓ |
| 146 | `.millisecond` | — | ✓ |
| 152 | `.microsecond` | — | ✓ |
| 158 | `.quarter` | — | ✓ |
| 159 | `.week` | — | ✓ |
| 160 | `.dayofyear` | — | ✓ |
| 164 | `.dayofweek` | — | ✓ |
| 172 | `.date` | — | ✓ |
| 173 | `.time` | — | ✓ |
| 175 | `.floor` | — | ✓ |
| 188 | `.strftime` | — | ✓ |
| 191 | `.format` | — | ✓ |
| 193 | `.epoch` | — | ✓ |
| 194 | `.last-day` | — | ✓ |
| 195 | `.lastday` | — | ✓ |
| 199 | `.tz-localize` | — | ✓ |
| 205 | `.tzlocalize` | — | ✓ |
| 208 | `.tz-convert` | — | ✓ |
| 214 | `.tzconvert` | — | ✓ |
| 217 | `.tz-offset` | — | ✓ |
| 226 | `.to-period` | — | ✓ |
| 232 | `.period-start` | — | ✓ |
| 235 | `.period-end` | — | ✓ |
| 243 | `.period-ordinal` | — | ✓ |

## lib/Duckula/Series.rakumod（28 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 112 | `.frame` | — | ✓ |
| 307 | `.index` | — | ✓ |
| 316 | `.loc` | $label | — |
| 412 | `.value-counts` | — | ✓ |
| 475 | `.fill-nulls` | $value | — |
| 505 | `.cast` | $type | — |
| 510 | `.astype` | $type | — |
| 515 | `.pipe` | &fn, @args, %kw | ✓ |
| 559 | `.add` | $other | — |
| 560 | `.subtract` | $other | — |
| 561 | `.multiply` | $other | — |
| 562 | `.divide` | $other | — |
| 563 | `.mod` | $other | — |
| 582 | `.eq` | $other | — |
| 583 | `.ne` | $other | — |
| 584 | `.gt` | $other | — |
| 585 | `.lt` | $other | — |
| 586 | `.ge` | $other | — |
| 587 | `.le` | $other | — |
| 621 | `.clip` | $lo, $hi | — |
| 674 | `.map` | &fn | — |
| 680 | `.apply` | &fn | — |
| 685 | `.where` | $cond, $other, @args, %extra | — |
| 706 | `.mask` | $cond, $other, @args, %extra | — |
| 807 | `.isin` | @vals, %extra | — |
| 818 | `.between` | $lo, $hi | — |
| 860 | `.starts-with` | $prefix | — |
| 861 | `.contains` | $needle | — |

## lib/Duckula/Session.rakumod（25 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 185 | `.sql` | @args, %extra | — |
| 222 | `.frame` | $types | — |
| 247 | `.frame` | $types | — |
| 299 | `.read-csv` | $names, $types, %extra | — |
| 337 | `.read-parquet` | %extra | — |
| 375 | `.read-sql` | @args, %extra | — |
| 428 | `.read-sqlite` | @args, %extra | — |
| 493 | `.to-sqlite` | $source | — |
| 563 | `.scan-csv` | $names, $types, %extra | — |
| 602 | `.scan-parquet` | %extra | — |
| 639 | `.read-json` | %extra | — |
| 661 | `.scan-json` | %extra | — |
| 692 | `.read-excel` | %extra | — |
| 730 | `.scan-excel` | %extra | — |
| 747 | `.describe-excel` | %extra | — |
| 776 | `.read-arrow` | %extra | — |
| 871 | `.describe-arrow` | %extra | — |
| 887 | `.execute` | @args, %extra | — |
| 910 | `.register-macro` | $params | — |
| 969 | `.insert` | @rows | — |
| 978 | `.create-table` | $source | — |
| 1015 | `.to-sql` | $source | — |
| 1060 | `.sql-on-frame` | @args | — |
| 1115 | `.retain-views` | @names | — |
| 1119 | `.release-views` | @names | — |

## lib/Duckula/Clean.rakumod（18 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 56 | `&flatten-args` | @raw | — |
| 69 | `&reject-named` | %extra | — |
| 78 | `&need-cols` | @cols, @names | — |
| 89 | `&private-name` | @names | — |
| 97 | `&cols-or-all` | @cols, @names | — |
| 102 | `&as-pairs` | $map | — |
| 134 | `&concat-sql` | @rels | — |
| 140 | `&check-same-columns` | @names-list | — |
| 168 | `&unique-sql` | @cols, @names | — |
| 230 | `&value-counts-sql` | @names | — |
| 270 | `&rename-items` | @names, $map | — |
| 315 | `&drop-items` | @names, @cols | — |
| 339 | `&null-predicate` | @cols | — |
| 355 | `&fill-mode` | $value | — |
| 383 | `&fill-expr` | $value | — |
| 410 | `&fill-items` | @cols, $value | — |
| 430 | `&quoted-list` | @cols | — |
| 480 | `&clean-ops-sql` | @names, %types, $cast, $coalesce, $rename, $drop-cols, $drop-null, $dedup | — |

## lib/Duckula/TimeSeries.rakumod（18 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 104 | `.sum` | — | ✓ |
| 105 | `.mean` | — | ✓ |
| 106 | `.min` | — | ✓ |
| 107 | `.max` | — | ✓ |
| 108 | `.count` | — | ✓ |
| 109 | `.std` | — | ✓ |
| 110 | `.var` | — | ✓ |
| 111 | `.median` | — | ✓ |
| 117 | `.sum` | — | ✓ |
| 118 | `.mean` | — | ✓ |
| 119 | `.min` | — | ✓ |
| 120 | `.max` | — | ✓ |
| 121 | `.count` | — | ✓ |
| 122 | `.std` | — | ✓ |
| 123 | `.var` | — | ✓ |
| 124 | `.median` | — | ✓ |
| 136 | `.mean` | — | ✓ |
| 183 | `.agg` | @exprs, %extra | ✓ |

## lib/Duckula/Feature.rakumod（13 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 48 | `&edge-literal` | $v | — |
| 53 | `&fmt-edge` | $v | — |
| 65 | `&distinct-values` | $conn | — |
| 73 | `&has-nulls` | $conn | — |
| 82 | `&dummy-label` | $value | — |
| 87 | `&dummy-prefix` | $prefix | — |
| 99 | `&dummy-items` | $conn, @names, @cols, $prefix | — |
| 150 | `&get-dummies-sql` | $conn, @names, @cols, $prefix | — |
| 169 | `&cut-cases` | @edges, $labels | — |
| 214 | `&equal-width-edges` | $min, $max | — |
| 229 | `&qcut-edges` | $conn | — |
| 289 | `&infer-type` | $v | — |
| 311 | `&values-sql` | @names, @rows, %types | — |

## lib/Duckula/IndexLabels.rakumod（12 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 23 | `&label-values` | $label | — |
| 32 | `&level-index` | @levels, $level | — |
| 50 | `&remove-level` | @levels, $level | — |
| 58 | `&swap-levels` | @levels, $a, $b | — |
| 68 | `&index-loc-expr` | @levels, $label | — |
| 113 | `.name` | — | ✓ |
| 146 | `.iterator` | — | ✓ |
| 147 | `.list` | — | ✓ |
| 170 | `.contains` | $label | — |
| 183 | `.get-level-values` | $level | ✓ |
| 192 | `.swaplevel` | $a, $b | — |
| 204 | `.droplevel` | $level | — |

## lib/Duckula/GroupBy.rakumod（9 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 56 | `.pipe` | &fn, @args, %kw | ✓ |
| 67 | `.spec` | @aggs, %extra | — |
| 130 | `.agg` | @aggs, %extra | ✓ |
| 159 | `.count` | — | ✓ |
| 170 | `.transform` | @exprs, %extra | ✓ |
| 219 | `.filter` | — | ✓ |
| 238 | `.head` | %extra | ✓ |
| 245 | `.nth` | %extra | ✓ |
| 294 | `.apply` | &fn | ✓ |

## lib/Duckula/Reshape.rakumod（9 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 64 | `&distinct-list` | @xs | — |
| 76 | `&explode-items` | @names, @cols | — |
| 97 | `&project-sql` | @items | — |
| 113 | `&unpivot-sql` | @on, @index | — |
| 134 | `&check-unpivot-columns` | @on, @index, @names | — |
| 155 | `&pivot-key-tuples` | $conn, @on, @params | — |
| 178 | `&pivot-keys` | $conn, @params | — |
| 213 | `&pivot-sql` | @on, @index, @values, @keys | — |
| 277 | `&sample-sql` | $frac | — |

## lib/Duckula/Index.rakumod（8 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 48 | `&check-index-column` | @names | — |
| 61 | `&iloc-predicate` | $rows | — |
| 115 | `&iloc-sql` | $rows, @names, $drop | — |
| 172 | `&check-index-cols` | @cols, @names | — |
| 188 | `&reindex-sql` | @keys, @rows, @names, $fill | — |
| 229 | `&align-binop-sql` | @keys | — |
| 251 | `&align-coalesce-sql` | @keys | — |
| 273 | `&combine-first-sql` | @keys, @lnames, @rnames | — |

## lib/Duckula/Dtype.rakumod（7 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 89 | `&dtype` | $spec, @categories | — |
| 164 | `&as-dtype` | $spec | — |
| 170 | `&infer-categories` | $session, @params | — |
| 181 | `&resolve-dtype` | $session, @params | — |
| 188 | `&check-dtype-nulls` | $session, @params | — |
| 207 | `&categorical-expr` | @categories | — |
| 240 | `.codes` | — | ✓ |

## lib/Duckula/Write.rakumod（7 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 81 | `&write-parquet` | $session | — |
| 111 | `&write-csv` | $session | — |
| 144 | `&write-json` | $session | — |
| 183 | `&write-excel` | $session, $rows, $names | — |
| 245 | `&create-table` | $session | — |
| 263 | `&insert-into` | $session | — |
| 279 | `&append-rows` | $session, @rows | — |

## lib/Duckula/FrameOps.rakumod（6 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 24 | `&normalize-condition` | $cond, @args | — |
| 45 | `&fill-expression` | $other | — |
| 71 | `&cell-literal` | $v | — |
| 84 | `&values-table` | @values | — |
| 131 | `&replace-column-sql` | @values, @names | — |
| 158 | `&add-column-sql` | @values, @names | — |

## lib/Duckula/SQLite.rakumod（6 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 69 | `&ensure-sqlite` | $session | — |
| 95 | `&attach-sqlite` | $session | — |
| 153 | `&detach-sqlite` | $session | — |
| 163 | `&read-sqlite-table` | $session | ✓ |
| 176 | `&read-sqlite` | $session, @args | ✓ |
| 226 | `&write-sqlite-table` | $session | — |

## lib/Duckula/Stats.rakumod（6 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 57 | `&norm-stat-cols` | $cols, @names | — |
| 78 | `&require-numeric` | @cols, %types | — |
| 141 | `&stats-matrix-sql` | @cols | — |
| 214 | `&row-stats-sql` | @cols | — |
| 228 | `&top-n-sql` | @by, $known | — |
| 272 | `&align-stat-sql` | @keys | — |

## lib/Duckula/SqlDb.rakumod（5 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 41 | `&attach-db` | $session | — |
| 83 | `&detach-db` | $session | — |
| 90 | `&list-dbs` | $session | — |
| 134 | `&table-exists` | $session | — |
| 157 | `&write-sql-table` | $session | — |

## lib/Duckula/RowsView.rakumod（4 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 17 | `.pull-one` | — | ✓ |
| 80 | `.AT-POS` | — | ✓ |
| 81 | `.AT-POS` | — | ✓ |
| 89 | `.AT-POS` | — | ✓ |

## lib/Duckula/Arrow.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 41 | `.from-frame` | $frame | — |
| 72 | `.chunks` | &code | — |

## lib/Duckula/ArrowIPC.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 13 | `&write-ipc` | $arrow | — |
| 28 | `&ipc-buf` | $arrow | — |

## lib/Duckula/AsOf.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 47 | `&asof-tolerance-sql` | $tolerance, $dtype | — |
| 60 | `&asof-layout` | @lnames, @rnames, $on, $by, $tolerance, $key-dtype | — |

## lib/Duckula/Decode.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 54 | `&val-decode` | $raw | — |
| 74 | `&column-decode` | $view | — |

## lib/Duckula/GroupOps.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 42 | `&crosstab-sql` | @keys, $fill-value, $values | — |
| 99 | `&pivot-table-sql` | @index, @on, @keys, @values, $fill-value | — |

## lib/Duckula/Guard.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 36 | `&check-sql` | $conn | — |
| 164 | `&apply-sandbox` | $conn | — |

## lib/Duckula/IO.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 43 | `&csv-source-sql` | $names, $types | — |
| 162 | `&excel-available` | $session | — |

## lib/Duckula/Join.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 118 | `&join-layout` | $lnames, $rnames, $on | — |
| 284 | `&join-frames` | $left, $right, $on | — |

## lib/Duckula/Plan.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 364 | `&plan-source` | @params, $view-holder | — |
| 368 | `&plan-filter` | @params | — |

## lib/Duckula/SQL.rakumod（2 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 124 | `&sql-literal` | $value | — |
| 390 | `&render-bindings` | @values | — |

## lib/Duckula/ArrowRead.rakumod（1 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 290 | `&read-arrow` | $session | — |

## lib/Duckula/ExcelRead.rakumod（1 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 489 | `&read-excel` | $session | ✓ |

## lib/Duckula/ExcelWrite.rakumod（1 条）

| 行 | 例程 | 缺参数 | 缺返回 |
|---|------|--------|--------|
| 282 | `&write-xlsx` | @names, @rows | — |

**合计 371 条**
