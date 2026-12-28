// The frame of one variant's map editor in a map prototype. It runs in a
// sandboxed iframe of its own (the editor uses page-wide ids), stands in for
// what the editor of mod_learningmap finds in the Moodle form, and reports the
// changed map in the map format to the page around it (map_prototype.js). The
// editor itself comes from the teacher's instance with the start message.
//
// The whole frame is this one function: map_prototype.js writes its source into
// the iframe, so it must not use anything outside of it.
function moocpEditorFrame() {
  'use strict';
  var SVG = 'http://www.w3.org/2000/svg';
  var XLINK = 'http://www.w3.org/1999/xlink';
  var modules = {};
  var started = false;

  function send(message) { window.parent.postMessage(message, '*'); }

  function fail(error) { send({ moocp: 'failed', reason: String(error && error.message || error) }); }

  function html(tag, attributes, parent) {
    var node = document.createElement(tag);
    Object.keys(attributes).forEach(function (k) { node.setAttribute(k, attributes[k]); });
    parent.appendChild(node);
    return node;
  }

  // What the editor asks of Moodle. It only renders the style sheet (the frame
  // has its own) and would show errors in a dialog.
  modules['core/templates'] = {
    prefetchTemplates: function () {},
    renderForPromise: function () { return Promise.resolve({ html: '', js: '' }); },
    replaceNode: function () {}
  };
  modules['core/notification'] = { exception: fail, saveCancel: function () {} };
  modules['core/str'] = { get_strings: function () { return Promise.resolve([]); } };

  window.define = function (name, dependencies, factory) {
    var exports = {};
    var result = factory.apply(null, dependencies.map(function (d) {
      if (d === 'exports') return exports;
      if (!modules[d]) throw new Error('unknown dependency ' + d);
      return modules[d];
    }));
    modules[name] = result || exports;
  };

  function styles(state) {
    var colours = state.farben || {}, shown = state.anzeige || {};
    var line = colours.linie || '#ffffff';
    // The page around it makes the frame as tall as the content.
    return 'html{overflow:hidden}body{margin:0;font-family:sans-serif}'
      + '#learningmap-editor-map svg{display:block;width:100%;height:auto;user-select:none;touch-action:none}'
      + '.learningmap-place{fill:' + (colours.ort || '#c01c28') + ';stroke:' + line + ';stroke-width:3px;stroke-opacity:'
      + (shown.umrandung_verbergen ? 0 : 1) + ';cursor:move}'
      + '.learningmap-path{stroke:' + line + ';stroke-width:3px;stroke-linecap:round;fill:none;cursor:pointer'
      + (shown.wege_verbergen ? ';opacity:.5' : '') + '}'
      + '.learningmap-path:hover{stroke:blue;stroke-width:6px}'
      + '.learningmap-place:hover{fill:blue}'
      + 'text{fill:' + (colours.text || line) + ';stroke:none;font:20px FreeSans,Arial,sans-serif;cursor:move'
      + (shown.beschriftung === false ? ';display:none' : '') + '}'
      + '.learningmap-emptyplace{opacity:.5}'
      + '.learningmap-targetplace{stroke-dasharray:1,1}'
      + '.learningmap-selected{stroke:green}'
      + '.learningmap-selected-activity-selector{stroke-dasharray:10}'
      + '#learningmap-activity-setting{display:none;padding:.5em;border:1px solid}'
      + 'label{margin-right:1em}[hidden]{display:none !important}';
  }

  // The map as the editor writes it into the form, and its placestore.
  function drawing(state, image, height) {
    var doc = document.implementation.createDocument(SVG, 'svg', null);
    var svg = doc.documentElement;
    function el(tag, attributes, parent, text) {
      var node = doc.createElementNS(SVG, tag);
      Object.keys(attributes).forEach(function (k) { node.setAttribute(k, attributes[k]); });
      if (text !== undefined) node.textContent = text;
      parent.appendChild(node);
      return node;
    }
    svg.setAttribute('viewBox', '0 0 800 ' + height);
    // Without the id of the form's image: the editor would measure it again once
    // it has loaded, for a new upload, and gets 0 in a frame not yet laid out.
    var background = el('image', {
      'class': 'learningmap-background-image', x: 0, y: 0, width: 800, height: height
    }, el('g', { id: 'backgroundGroup' }, svg));
    background.setAttributeNS(XLINK, 'xlink:href', image);
    var paths = el('g', { id: 'pathsGroup' }, svg), places = el('g', { id: 'placesGroup' }, svg);
    var byId = {}, noStartNamed = state.orte.every(function (o) { return o.startort === undefined || o.startort === null; });
    state.orte.forEach(function (o) { byId[o.id] = o; });
    // New places get numbers above the highest; the others keep theirs, also with
    // gaps, so that a changed existing map stays the same places.
    var next = Math.max.apply(null, state.orte.map(function (o) { return Number(o.id.slice(1)); })) + 1;
    var store = { id: next, places: [], paths: [], startingplaces: [], targetplaces: [] };
    (state.wege || []).forEach(function (w) {
      var a = byId[w.von], b = byId[w.nach], bow = w.bogen;
      var id = 'p' + w.von.slice(1) + '_' + w.nach.slice(1);
      el('path', {
        id: id, 'class': 'learningmap-path',
        d: 'M ' + a.x + ' ' + a.y + (bow
          ? ' Q ' + (2 * bow.x - (a.x + b.x) / 2) + ' ' + (2 * bow.y - (a.y + b.y) / 2) + ', ' + b.x + ' ' + b.y
          : ' L ' + b.x + ' ' + b.y)
      }, paths);
      store.paths.push({ id: id, fid: w.von, sid: w.nach, strokecolor: null, strokedasharray: null, hidepath: null });
    });
    state.orte.forEach(function (o, n) {
      var link = el('a', { id: 'a' + o.id.slice(1), tabindex: '0' }, places);
      el('circle', {
        id: o.id, cx: o.x, cy: o.y, r: 10,
        'class': 'learningmap-place learningmap-draggable' + (o.ziel ? '' : ' learningmap-emptyplace')
          + (o.zielort ? ' learningmap-targetplace' : '')
      }, link);
      var label = o.ziel ? o.ziel.name : (o.titel || '');
      var offset = o.beschriftung || { dx: 15, dy: 15 };
      el('title', { id: 'title' + o.id }, link, label);
      el('text', { id: 'text' + o.id, x: o.x, y: o.y, dx: offset.dx, dy: offset.dy }, link, label);
      store.places.push({
        id: o.id, linkId: 'a' + o.id.slice(1), linkedActivity: o.ziel ? o.ziel.cmid : null,
        placecolor: null, visitedcolor: null
      });
      if (o.startort || (noStartNamed && n === 0)) store.startingplaces.push(o.id);
      if (o.zielort) store.targetplaces.push(o.id);
    });
    // Labels can only be dragged where they are shown.
    store.showtext = (state.anzeige || {}).beschriftung !== false;
    store.width = 800;
    store.height = height;
    return { svg: new XMLSerializer().serializeToString(doc), store: JSON.stringify(store) };
  }

  // Moodle's build returns a default export as the module itself.
  function placestoreObject() {
    var module = modules['mod_learningmap/placestore'];
    return module.default || module;
  }

  // The map format of what the editor holds now. What was not touched keeps its
  // value from [before], however exact it was.
  function read(before, known, height) {
    var store = placestoreObject().getPlacestore();
    function node(id) { return document.getElementById(id); }
    function value(n, old, min, max) {
      if (old !== undefined && Math.abs(n - old) < 0.01) return old;
      return Math.round(Math.min(Math.max(n, min), max) * 10) / 10;
    }
    var places = store.places.map(function (p) {
      var circle = node(p.id), text = node('text' + p.id), old = known[p.id] || {};
      var o = Object.assign({}, old, {
        id: p.id,
        x: value(Number(circle.getAttribute('cx')), old.x, 0, 800),
        y: value(Number(circle.getAttribute('cy')), old.y, 0, height)
      });
      if (text) {
        var offset = old.beschriftung || {};
        o.beschriftung = {
          dx: value(Number(text.getAttribute('dx')), offset.dx, -800, 800),
          dy: value(Number(text.getAttribute('dy')), offset.dy, -800, 800)
        };
        if (!o.ziel) o.titel = text.textContent;
      }
      delete o.startort;
      delete o.zielort;
      if (store.startingplaces.indexOf(p.id) >= 0) o.startort = true;
      // Said for every place, or the first one would count as the start.
      else if (!store.startingplaces.length) o.startort = false;
      if (store.targetplaces.indexOf(p.id) >= 0) o.zielort = true;
      return o;
    });
    var paths = store.paths.map(function (w) {
      var path = { von: w.fid, nach: w.sid };
      var bent = /Q\s+(\S+)\s+([^\s,]+)/.exec(node(w.id).getAttribute('d'));
      if (bent) {
        // The form holds the control point, the format the point the curve runs through.
        var a = node(w.fid), b = node(w.sid);
        var old = (before.wege || []).filter(function (x) { return x.von === w.fid && x.nach === w.sid; })[0];
        var bow = old && old.bogen || {};
        path.bogen = {
          x: value((Number(bent[1]) + (Number(a.getAttribute('cx')) + Number(b.getAttribute('cx'))) / 2) / 2,
            bow.x, 0, 800),
          y: value((Number(bent[2]) + (Number(a.getAttribute('cy')) + Number(b.getAttribute('cy'))) / 2) / 2,
            bow.y, 0, height)
        };
      }
      return path;
    });
    return Object.assign({}, before, { orte: places, wege: paths });
  }

  function start(message) {
    var state = message.state, height = message.height;
    html('style', {}, document.head).textContent = styles(state);
    var map = html('div', { id: 'learningmap-editor-map', 'class': 'learningmap-mapcontainer' }, document.body);
    var panel = html('div', { id: 'learningmap-activity-setting' }, document.body);
    var nameLabel = html('label', {}, panel);
    nameLabel.append('Name ');
    var name = html('input', { id: 'moocp-place-name', maxlength: '80' }, nameLabel);
    // The editor fills and reads these; which activity a place links to is not
    // chosen here, so the selector stays out of sight.
    var selector = html('select', { id: 'learningmap-activity-selector', hidden: '' }, panel);
    html('div', { id: 'learningmap-activity-hidden-warning', hidden: '' }, panel);
    ['starting', 'target'].forEach(function (kind) {
      var label = html('label', {}, panel);
      html('input', { type: 'checkbox', id: 'learningmap-activity-' + kind }, label);
      label.append(kind === 'starting' ? ' Startort' : ' Zielort');
    });
    html('div', { id: 'learningmap-advanced-settings', hidden: '' }, document.body);
    html('p', {}, document.body).textContent = 'Ziehen: Ort, Beschriftung oder Weg (wird zum Bogen). '
      + 'Doppelklick: auf freie Fläche neuer Ort, auf Ort oder Weg löschen. Neuer Weg: zwei Orte nacheinander '
      + 'anklicken. Rechtsklick auf einen Ort: Name, Start und Ziel.';

    var known = {};
    state.orte.forEach(function (o) {
      known[o.id] = o;
      if (o.ziel) html('option', { value: o.ziel.cmid }, selector).textContent = o.ziel.name;
    });
    var form = drawing(state, message.image, height);
    html('textarea', { id: 'id_svgcode', hidden: '' }, document.body).value = form.svg;
    html('input', { type: 'hidden', name: 'placestore' }, document.body).value = form.store;

    message.modules.forEach(function (source) {
      // As a script element, so that no character of the source needs escaping.
      var script = document.createElement('script');
      script.textContent = source;
      document.body.appendChild(script);
    });
    var editor = modules['mod_learningmap/learningmap'];
    if (!editor || !modules['mod_learningmap/placestore']) throw new Error('the modules did not load');

    Promise.resolve(editor.init()).then(function () {
      started = true;
      var named = null;
      function places() { return placestoreObject().getPlacestore().places; }
      function report() {
        send({ moocp: 'state', state: read(state, known, height) });
      }
      function rename(id, text) {
        ['text', 'title'].forEach(function (tag) { document.getElementById(tag + id).textContent = text; });
      }
      map.addEventListener('contextmenu', function (e) {
        named = e.target.classList.contains('learningmap-place') ? e.target.id : null;
        nameLabel.hidden = !named || !!(known[named] && known[named].ziel);
        if (named) name.value = document.getElementById('text' + named).textContent;
        report();
      });
      name.addEventListener('input', function () {
        rename(named, name.value);
        report();
      });
      var count = places().length;
      // After the editor's own handlers.
      function changed() {
        setTimeout(function () {
          var now = places();
          if (now.length > count) {
            var added = now[now.length - 1].id;
            rename(added, 'Neuer Ort ' + added.slice(1));
            // The editor's own panel for the new place, to name it.
            document.getElementById(added).dispatchEvent(new MouseEvent('contextmenu', { bubbles: true }));
            name.select();
          }
          count = now.length;
          report();
        });
      }
      ['click', 'dblclick', 'mouseup', 'touchend', 'change'].forEach(function (type) {
        document.addEventListener(type, changed, true);
      });
      // Dragging also ends where the pointer leaves the map.
      map.querySelector('svg').addEventListener('mouseleave', changed);
      // Once the frame is laid out, and whenever the panel comes or goes.
      new ResizeObserver(function () {
        var tall = Math.ceil(document.documentElement.getBoundingClientRect().height);
        if (tall) send({ moocp: 'size', height: tall });
      }).observe(document.documentElement);
    }).catch(fail);
  }

  // Only while starting: a later slip of the editor must not take it away.
  window.addEventListener('error', function (e) { if (!started) fail(e.message); });
  window.addEventListener('message', function (e) {
    if (e.source !== window.parent || e.data.moocp !== 'start') return;
    try { start(e.data); } catch (error) { fail(error); }
  });
  send({ moocp: 'ready' });
}
