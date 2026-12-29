// Built by moocp into every map prototype (lib/moodle/lernlandkarte_prototyp.dart
// describes the contract with the free HTML). It draws per variant what learners
// see, computed like mod_learningmap does it on the server (mapworker.php), with
// the appearance of the plugin's style sheet, and gives back the data block.
//
// window.moocpPrototype.variants[n] = {id, state, host, setState(state), show()}
// is the seam for an editor: it changes the state and calls setState. The built
// in editor is the one of the plugin, mounted inline for the active variant
// (map_editor.js) so it works inside sandboxed embedded HTML previews as well
// as standalone browsers without DOM-id collisions across variants.
(function () {
  'use strict';
  var SVG = 'http://www.w3.org/2000/svg';
  var data = JSON.parse(document.getElementById('moocp-prototype-data').textContent);
  var activeEditor = null;

  function el(tag, attributes, parent) {
    var node = document.createElementNS(SVG, tag);
    Object.keys(attributes || {}).forEach(function (k) { node.setAttribute(k, attributes[k]); });
    if (parent) parent.appendChild(node);
    return node;
  }

  function button(label, action) {
    var b = document.createElement('button');
    b.type = 'button';
    b.textContent = label;
    b.addEventListener('click', action);
    return b;
  }

  function look(state) {
    var colours = state.farben || {}, shown = state.anzeige || {};
    var line = colours.linie || '#ffffff';
    function on(name) { return shown[name] === undefined ? name === 'beschriftung' : shown[name]; }
    return {
      place: colours.ort || '#c01c28', visited: colours.besucht || '#26a269', line: line,
      text: colours.text || line,
      labels: on('beschriftung'), showAll: on('alles_zeigen'), hidePaths: on('wege_verbergen'),
      fog: on('nebel'), checkmark: on('haekchen'), pulse: on('pulsieren'), hover: on('hervorheben'),
      wayGone: on('gegangener_weg'), noOutline: on('umrandung_verbergen')
    };
  }

  function styles(l) {
    return ':host{display:block}p:empty{display:none}button{margin:0 .5em .5em 0}textarea{width:100%;height:12em}'
      + 'svg{display:block;width:100%;height:auto}'
      + '.moocp-error{margin:.5em 0;padding:.5em .75em;border:1px solid #b42318;border-radius:4px;background:#fef3f2;color:#7a271a}'
      + '[hidden]{display:none !important}'
      + '.place{fill:' + l.place + ';stroke:' + l.line + ';stroke-width:3px;stroke-opacity:' + (l.noOutline ? 0 : 1) + '}'
      + '.visited{fill:' + l.visited + '}'
      + '.reachable{cursor:pointer}'
      + '.target{stroke-dasharray:1,1}'
      + '.path{stroke:' + l.line + ';stroke-width:3px;stroke-linecap:round;fill:none}'
      + '.faded{filter:grayscale(50%);opacity:.2}'
      + '.locked{filter:grayscale(50%);opacity:.5}'
      + '.waygone{stroke:' + l.visited + '}'
      + 'text{fill:' + l.text + ';stroke:none;font:20px FreeSans,Arial,sans-serif' + (l.labels ? '' : ';display:none') + '}'
      + '.checkmark{stroke:' + l.line + ';stroke-width:3px;stroke-linecap:round;fill:none}'
      + (l.hover ? '.reachable:hover{animation:none;stroke-width:5px;stroke-opacity:1}' : '')
      + (l.pulse ? '.reachable:not(.visited){animation:pulse 1.5s infinite;stroke-opacity:1}'
          + '@keyframes pulse{50%{stroke-width:7px}}' : '');
  }

  // What learners see after they have completed the activities [done] (cmids in
  // the order of completion).
  function view(state, hidden, done, l) {
    var places = state.orte || [];
    function there(o) { return !!o.ziel && hidden.indexOf(o.ziel.cmid) < 0; }
    var byId = {};
    places.forEach(function (o) { byId[o.id] = o; });
    var shown = places.filter(there);
    var noStartNamed = places.every(function (o) { return o.startort === undefined || o.startort === null; });
    var completed = shown.filter(function (o) { return done.indexOf(o.ziel.cmid) >= 0; }).map(function (o) { return o.id; });
    var active = {};
    shown.forEach(function (o) {
      if (o.startort || (noStartNamed && o === places[0]) || completed.indexOf(o.id) >= 0) active[o.id] = true;
    });
    var paths = (state.wege || []).filter(function (w) {
      return there(byId[w.von]) && there(byId[w.nach]);
    });
    var open = paths.map(function (w) {
      var walked = completed.indexOf(w.von) >= 0 || completed.indexOf(w.nach) >= 0;
      if (walked) { active[w.von] = true; active[w.nach] = true; }
      return walked && !l.hidePaths;
    });
    var locked = shown.filter(function (o) { return !active[o.id]; }).map(function (o) { return o.id; });
    // Without "alles zeigen" what is not reached is not there at all.
    var drawn = shown.filter(function (o) { return l.showAll || active[o.id]; });
    var ids = drawn.map(function (o) { return o.id; });
    // The first path between the places of two activities, -1 if there is none.
    function pathBetween(cmidA, cmidB) {
      var from = shown.filter(function (o) { return o.ziel.cmid === cmidA; });
      var to = shown.filter(function (o) { return o.ziel.cmid === cmidB; });
      for (var a = 0; a < from.length; a++) {
        for (var b = 0; b < to.length; b++) {
          for (var k = 0; k < paths.length; k++) {
            var w = paths[k];
            if ((w.von === from[a].id && w.nach === to[b].id) || (w.nach === from[a].id && w.von === to[b].id)) return k;
          }
        }
      }
      return -1;
    }
    var gone = {};
    if (l.wayGone) {
      var order = done.filter(function (cmid) { return shown.some(function (o) { return o.ziel.cmid === cmid; }); });
      for (var i = 0; i + 1 < order.length; i++) {
        // Walked from the last one completed before that a path leads from.
        for (var j = i; j >= 0; j--) {
          var walkedPath = pathBetween(order[j], order[i + 1]);
          if (walkedPath >= 0) {
            gone[walkedPath] = true;
            break;
          }
        }
      }
    }
    return {
      byId: byId, places: drawn, completed: completed, active: active,
      incomplete: locked.length > 0 || shown.length < places.length,
      paths: paths.map(function (w, n) { return { way: w, open: open[n], gone: !!gone[n] }; })
        .filter(function (p) { return ids.indexOf(p.way.von) >= 0 && ids.indexOf(p.way.nach) >= 0; })
    };
  }

  function draw(v) {
    var state = v.state, l = look(state), seen = view(state, v.hidden, v.done, l);
    v.style.textContent = styles(l);
    var svg = el('svg', { viewBox: '0 0 800 ' + v.height, role: 'application' });
    var alt = state.alternativtext || {};
    el('title', {}, svg).textContent = alt.titel || '';
    el('desc', {}, svg).textContent = alt.beschreibung || '';
    el('filter', { id: 'blur' }, el('defs', {}, svg)).appendChild(el('feGaussianBlur', { stdDeviation: 7 }));
    el('image', { x: 0, y: 0, width: 800, height: v.height, href: v.image }, svg);
    var paths = el('g', {}, svg), places = el('g', {}, svg), corners = [];
    seen.paths.forEach(function (p) {
      if (l.hidePaths || (!p.open && !l.showAll)) return;
      var a = seen.byId[p.way.von], b = seen.byId[p.way.nach], bow = p.way.bogen;
      var d = 'M ' + a.x + ' ' + a.y + (bow
        ? ' Q ' + (2 * bow.x - (a.x + b.x) / 2) + ' ' + (2 * bow.y - (a.y + b.y) / 2) + ', ' + b.x + ' ' + b.y
        : ' L ' + b.x + ' ' + b.y);
      el('path', {
        d: d, 'class': 'path' + (p.open ? '' : ' faded') + (p.gone ? ' waygone' : ''),
        'data-weg': p.way.von + '-' + p.way.nach
      }, paths);
    });
    // Bows count for the fog, whether their path is visible or not.
    if (!l.hidePaths) {
      seen.paths.forEach(function (p) { if (p.way.bogen) corners.push(p.way.bogen); });
    }
    var labels = [];
    seen.places.forEach(function (o) {
      var reachable = !!seen.active[o.id], done = seen.completed.indexOf(o.id) >= 0;
      var group = el('g', { 'class': reachable ? '' : 'locked', 'data-ort': o.id }, places);
      var circle = el('circle', {
        cx: o.x, cy: o.y, r: 10,
        'class': 'place' + (reachable ? ' reachable' : '') + (done ? ' visited' : '') + (o.zielort ? ' target' : '')
      }, group);
      var offset = o.beschriftung || { dx: 15, dy: 15 };
      var name = o.ziel.name;
      el('title', {}, group).textContent = name;
      var text = el('text', { x: o.x, y: o.y, dx: offset.dx, dy: offset.dy }, group);
      text.textContent = name;
      labels.push(text);
      corners.push(o);
      if (done && l.checkmark) {
        el('path', { d: 'M -5 0 L -2 3 L 4 -2', 'class': 'checkmark', transform: 'translate(' + o.x + ' ' + o.y + ')' }, group);
      }
      if (reachable) {
        circle.addEventListener('click', function () {
          if (v.done.indexOf(o.ziel.cmid) < 0) { v.done.push(o.ziel.cmid); draw(v); }
        });
      }
    });
    v.map.replaceChildren(svg);
    // Moodle cuts off at the edge of the map what runs beyond it.
    v.cut.textContent = labels.filter(function (t) {
      var box = l.labels ? t.getBBox() : null;
      return box && (box.x < 0 || box.y < 0 || box.x + box.width > 800 || box.y + box.height > v.height);
    }).map(function (t) { return 'Beschriftung „' + t.textContent + '“ läuft über den Kartenrand und wird abgeschnitten.'; })
      .join(' ');
    if (l.fog && seen.incomplete && corners.length) fog(places, corners, l.labels ? labels : [], v.height);
  }

  // A rectangle around what is there stays clear.
  function fog(group, corners, labels, height) {
    var xs = corners.map(function (c) { return c.x; }), ys = corners.map(function (c) { return c.y; });
    labels.forEach(function (t) {
      var box = t.getBBox();
      xs.push(box.x, box.x + box.width);
      ys.push(box.y, box.y + box.height);
    });
    var minX = Math.min.apply(null, xs), maxX = Math.max.apply(null, xs);
    var minY = Math.min.apply(null, ys), maxY = Math.max.apply(null, ys);
    var padding = maxX - minX < 100 && maxY - minY < 100 ? 50 : 15;
    minX = Math.max(0, minX - padding);
    minY = Math.max(0, minY - padding);
    maxX = Math.min(800, maxX + padding);
    maxY = Math.min(height, maxY + padding);
    el('path', {
      'class': 'fog', fill: '#ffffff', filter: 'url(#blur)', 'fill-rule': 'evenodd', 'pointer-events': 'none',
      d: 'M 0 0 L 0 ' + height + ' L 800 ' + height + ' L 800 0 Z M ' + minX + ' ' + minY + ' L ' + maxX + ' ' + minY
        + ' L ' + maxX + ' ' + maxY + ' L ' + minX + ' ' + maxY + ' Z'
    }, group);
  }

  function closeEditor(v) {
    if (!activeEditor) return;
    if (v && activeEditor.variant !== v) return;
    var target = activeEditor.variant;
    var unmount = activeEditor.unmount;
    activeEditor = null;
    unmount();
    target.editing = false;
    target.toggle.textContent = 'Karte bearbeiten';
    target.map.hidden = false;
    target.cut.hidden = false;
    draw(target);
  }

  function showEditorError(v, reason) {
    if (activeEditor && activeEditor.variant === v) {
      var unmount = activeEditor.unmount;
      activeEditor = null;
      unmount();
    }
    v.editing = false;
    v.toggle.textContent = 'Karte bearbeiten';
    v.toggle.hidden = true;
    v.map.hidden = false;
    v.cut.hidden = false;
    v.error.textContent = 'Der Karteneditor konnte nicht gestartet werden (passt nicht zur Plugin-Version oder wird in dieser Umgebung blockiert: '
      + reason + '). Durchspielen und „Stand kopieren“ funktionieren weiter.';
    v.error.hidden = false;
    draw(v);
  }

  // Between moving things and playing through as a learner. Only one variant
  // mounts the editor at a time so document-wide element ids never collide.
  function edit(v) {
    if (v.editing) {
      closeEditor(v);
      return;
    }
    closeEditor();
    v.error.textContent = '';
    v.error.hidden = true;
    v.editing = true;
    v.toggle.textContent = 'Als Lernende ansehen';
    v.map.hidden = true;
    v.cut.hidden = true;

    var container = document.createElement('div');
    container.id = 'moocp-editor-root';
    container.setAttribute('data-moocp-editor', v.id);
    container.setAttribute('slot', 'editor');
    v.host.appendChild(container);

    var failed = false;
    var handle = moocpMountEditor({
      container: container,
      modules: data.editor,
      state: v.state,
      image: v.image,
      height: v.height,
      onState: function (nextState) { v.state = nextState; },
      onError: function (reason) {
        failed = true;
        showEditorError(v, reason);
      }
    });
    if (!failed) activeEditor = { variant: v, unmount: handle.unmount };
  }

  // The data block of the shown variant, on the clipboard or else in a field.
  function copy(v) {
    var text = JSON.stringify(v.state, null, 2);
    v.note.textContent = '';
    v.field.hidden = true;
    function fallback() {
      v.field.value = text;
      v.field.hidden = false;
      v.field.focus();
      v.field.select();
      v.note.textContent = 'Kopieren ging nicht: Text markieren und kopieren.';
    }
    if (!navigator.clipboard) return fallback();
    navigator.clipboard.writeText(text).then(function () { v.note.textContent = 'Stand kopiert.'; }, fallback);
  }

  var variants = Array.prototype.map.call(document.querySelectorAll('[data-moocp-variante]'), function (element) {
    var id = element.getAttribute('data-moocp-variante');
    var built = data.variants[id];
    var host = element.querySelector('[data-moocp-karte]');
    var root = host.attachShadow({ mode: 'open' });
    var editorSlot = document.createElement('slot');
    editorSlot.name = 'editor';
    var v = {
      id: id,
      title: element.getAttribute('data-moocp-titel') || id,
      element: element,
      host: host,
      image: built.image,
      height: built.height,
      hidden: built.hidden,
      done: [],
      state: JSON.parse(element.querySelector('script[type="application/json"]').textContent),
      style: document.createElement('style'),
      map: document.createElement('div'),
      note: document.createElement('span'),
      error: document.createElement('div'),
      cut: document.createElement('p'),
      field: document.createElement('textarea'),
      setState: function (state) {
        v.state = state;
        if (v.editing) {
          closeEditor(v);
          edit(v);
        } else {
          draw(v);
        }
      },
      show: function () { show(v); }
    };
    v.error.className = 'moocp-error';
    v.error.setAttribute('role', 'alert');
    v.error.hidden = true;
    v.field.hidden = true;
    v.field.readOnly = true;
    v.toggle = button('Karte bearbeiten', function () { edit(v); });
    v.toggle.hidden = !data.editor;
    root.append(
      v.style,
      v.toggle,
      button('Von vorn', function () { v.done = []; if (v.editing) closeEditor(v); else draw(v); }),
      button('Stand kopieren', function () { copy(v); }),
      v.note, v.error, v.map, editorSlot, v.cut, v.field
    );
    return v;
  });

  var bar = document.createElement('nav');
  bar.setAttribute('data-moocp-umschalter', '');
  var switches = variants.map(function (v) {
    var b = button(v.title, function () { show(v); });
    b.style.margin = '0 .5em .5em 0';
    bar.appendChild(b);
    return b;
  });
  var style = document.createElement('style');
  style.textContent = '[data-moocp-variante][hidden]{display:none !important}'
    + '[data-moocp-umschalter] button[aria-pressed="true"]{font-weight:bold}';
  document.head.appendChild(style);
  if (variants.length > 1) document.body.prepend(bar);

  function show(shown) {
    if (activeEditor && activeEditor.variant !== shown) closeEditor();
    variants.forEach(function (v, n) {
      v.element.hidden = v !== shown;
      switches[n].setAttribute('aria-pressed', String(v === shown));
    });
    if (!shown.editing) draw(shown);
  }

  window.moocpPrototype = { variants: variants };
  show(variants[0]);
})();
