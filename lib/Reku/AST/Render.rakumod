use JSON::Fast;

# =============================================================================
# Reku::AST::Render —— rakuast-json 文档渲染：tree / dot / mermaid / 自包含 HTML。
# =============================================================================
unit module Reku::AST::Render;

sub html-escape(Str:D $s --> Str:D) {
    $s.subst('&', '&amp;', :g).subst('<', '&lt;', :g).subst('>', '&gt;', :g)
      .subst('"', '&quot;', :g).subst("'", '&#39;', :g);
}

sub dot-escape(Str:D $s --> Str:D) {
    $s.subst('\\', '\\\\', :g).subst('"', '\\"', :g).subst("\n", '\\n', :g);
}

sub fields-summary($n --> Str:D) {
    return '' unless ($n<fields> // Empty) ~~ Hash && $n<fields>.elems;
    $n<fields>.sort({ .key }).map(-> $p { $p.key ~ '=' ~ ($p.value // 'null') }).join(' ');
}

sub range-str($r --> Str:D) {
    return '-' unless $r.defined;
    "{$r<start>[0]}:{$r<start>[1]}..{$r<end>[0]}:{$r<end>[1]}";
}

our sub render-tree($doc --> Str:D) is export {
    my @nodes = @($doc<nodes>);
    my %by-id = @nodes.map(-> $n { $n<id> => $n });
    my @lines;
    my sub emit($n, Int $depth --> Nil) {
        my Str $fs = fields-summary($n);
        @lines.push: ('  ' x $depth) ~ "[{$n<id>}] {$n<type>} " ~ range-str($n<range>)
            ~ ($fs.chars ?? " $fs" !! '') ~ (($n<unsupported> // False) ?? ' (unsupported)' !! '');
        for @($n<children>) -> $cid {
            emit(%by-id{$cid}, $depth + 1) if %by-id{$cid}:exists;
        }
    }
    emit(@nodes[0], 0) if @nodes.elems;
    @lines.join("\n") ~ "\n";
}

our sub render-dot($doc --> Str:D) is export {
    my @nodes = @($doc<nodes>);
    my @lines = ('digraph ast {', '  node [shape=box, fontname="monospace", fontsize=10];');
    for @nodes -> $n {
        my Str $fs = fields-summary($n);
        my Str $label = $n<type> ~ (($n<range> // Any).defined ?? "\n" ~ range-str($n<range>) !! '')
            ~ ($fs.chars ?? "\n" ~ $fs !! '');
        @lines.push: '  n' ~ $n<id> ~ ' [label="' ~ dot-escape($label) ~ '"];';
    }
    for @nodes -> $n {
        for @($n<children>) -> $cid {
            @lines.push: '  n' ~ $n<id> ~ ' -> n' ~ $cid ~ ';';
        }
    }
    @lines.push: '}';
    @lines.join("\n") ~ "\n";
}

our sub render-mermaid($doc --> Str:D) is export {
    my @nodes = @($doc<nodes>);
    my @lines = ('graph TD');
    for @nodes -> $n {
        my Str $fs = fields-summary($n);
        my Str $label = $n<type> ~ ($fs.chars ?? ' ' ~ $fs !! '');
        $label = $label.subst('"', '#quot;', :g).subst("\n", ' ', :g);
        @lines.push: '  n' ~ $n<id> ~ '["' ~ $label ~ '"]';
    }
    for @nodes -> $n {
        for @($n<children>) -> $cid {
            @lines.push: '  n' ~ $n<id> ~ ' --> n' ~ $cid;
        }
    }
    @lines.join("\n") ~ "\n";
}

#| 自包含交互式 HTML 查看器（内联 CSS/JS，无外部网络资源）。
our sub render-html(
    $doc,
    Str:D :$title = 'RakuAST',
    Str:D :$source = '',
    --> Str:D
) is export {
    my Str $json = to-json($doc, :sorted-keys, :!pretty).subst('</', '<\/', :g);
    my Str $src-html = html-escape($source);
    my Str $title-html = html-escape($title);
    qq:to/HTML/;
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <title>{$title-html} · AST</title>
    <style>
      body \{ font-family: system-ui, sans-serif; margin: 0; display: flex; height: 100vh; \}
      #side \{ width: 38%; min-width: 280px; overflow: auto; border-right: 1px solid #ccc; padding: 10px; box-sizing: border-box; \}
      #main \{ flex: 1; overflow: auto; padding: 10px; box-sizing: border-box; \}
      .node \{ cursor: pointer; white-space: pre-wrap; font-family: ui-monospace, Consolas, monospace; font-size: 12px; padding: 1px 2px; border-radius: 3px; \}
      .node:hover, .node.sel \{ background: #e6f0ff; \}
      .type \{ color: #0b4f9c; font-weight: 600; \}
      .range \{ color: #777; \}
      .fields \{ color: #8a3b00; \}
      .kids \{ margin-left: 14px; border-left: 1px dotted #ccc; padding-left: 6px; \}
      pre \{ white-space: pre-wrap; font-family: ui-monospace, Consolas, monospace; font-size: 12px; margin: 0; \}
      #detail \{ background: #f7f7f9; padding: 8px; border: 1px solid #ddd; margin-bottom: 10px; \}
      #filter \{ width: 100%; box-sizing: border-box; margin-bottom: 8px; padding: 4px; \}
    </style>
    </head>
    <body>
    <div id="side">
      <input id="filter" placeholder="filter by type...">
      <div id="tree"></div>
    </div>
    <div id="main">
      <div id="detail">click a node</div>
      <pre id="src">{$src-html}</pre>
    </div>
    <script id="ast-data" type="application/json">{$json}</script>
    <script>
    (function() \{
      const doc = JSON.parse(document.getElementById('ast-data').textContent);
      const byId = new Map(doc.nodes.map(n => [n.id, n]));
      const tree = document.getElementById('tree');
      const detail = document.getElementById('detail');
      function esc(s) \{ return String(s).replace(/[&<>"]/g, c => (\{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'\}[c])); \}
      function rangeStr(r) \{ return r ? r.start[0]+':'+r.start[1]+'..'+r.end[0]+':'+r.end[1] : '-'; \}
      function fieldsStr(f) \{ return Object.keys(f || \{\}).sort().map(k => k+'='+f[k]).join(' '); \}
      function render(id) \{
        const n = byId.get(id); if (!n) return null;
        const el = document.createElement('div');
        const row = document.createElement('div');
        row.className = 'node'; row.dataset.id = id;
        row.innerHTML = '<span class="type">['+n.id+'] '+esc(n.type)+'</span> <span class="range">'+rangeStr(n.range)+'</span> <span class="fields">'+esc(fieldsStr(n.fields))+'</span>';
        row.onclick = (e) => \{ e.stopPropagation(); show(n); \};
        el.appendChild(row);
        const kids = document.createElement('div'); kids.className = 'kids';
        for (const c of (n.children || [])) \{ const k = render(c); if (k) kids.appendChild(k); \}
        if ((n.children || []).length) el.appendChild(kids);
        return el;
      \}
      function show(n) \{
        document.querySelectorAll('.node.sel').forEach(e => e.classList.remove('sel'));
        const row = document.querySelector('.node[data-id="'+n.id+'"]'); if (row) row.classList.add('sel');
        detail.innerHTML = '<b>'+esc(n.type)+'</b> (#'+n.id+')<br>path: '+esc(n.path || '')+'<br>range: '+rangeStr(n.range)+'<br>fields: <code>'+esc(JSON.stringify(n.fields || \{\}))+'</code>';
        const src = document.getElementById('src');
        if (n.range) \{
          const text = src.textContent;
          const total = n.range.to - n.range.from;
          if (total >= 0 && n.range.from >= 0 && n.range.from + total <= text.length) \{
            const before = text.slice(0, n.range.from), hit = text.slice(n.range.from, n.range.from + total), after = text.slice(n.range.from + total);
            src.innerHTML = esc(before) + '<mark>' + esc(hit) + '</mark>' + esc(after);
          \}
        \}
      \}
      const rootEl = render(doc.root);
      if (rootEl) tree.appendChild(rootEl);
      document.getElementById('filter').oninput = (e) => \{
        const q = e.target.value.toLowerCase();
        document.querySelectorAll('#tree .node').forEach(row => \{
          const t = row.querySelector('.type').textContent.toLowerCase();
          row.style.display = (!q || t.includes(q)) ? '' : 'none';
        \});
      \};
    \})();
    </script>
    </body>
    </html>
    HTML
}
