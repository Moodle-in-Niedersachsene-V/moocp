// The inline mount of one variant's map editor in a map prototype. It runs
// directly in the prototype document (without a nested iframe/postMessage,
// which embedded AI tool previews often block), stands in for what the editor
// of mod_learningmap finds in the Moodle form, and reports the changed map in
// the map format to map_prototype.js. Only one variant is mounted at a time so
// the plugin's document-wide element ids never collide across variants.
function moocpMountEditor(options) {
  'use strict';
  var SVG = 'http://www.w3.org/2000/svg';
  var XLINK = 'http://www.w3.org/1999/xlink';
  var container = options.container;
  var modules = {};
  var started = false;
  var disposed = false;
  var startupTimer = null;
  var notice = null;
  var cleanups = [];

  function cleanup() {
    if (startupTimer !== null) {
      clearTimeout(startupTimer);
      startupTimer = null;
    }
    while (cleanups.length) {
      try { cleanups.pop()(); } catch (_) {}
    }
  }

  function unmount() {
    if (disposed) return;
    disposed = true;
    cleanup();
    if (container) {
      container.replaceChildren();
      container.remove();
    }
  }

  function fail(error) {
    if (disposed || started) return;
    var reason = String(error && error.message || error || 'Unbekannter Fehler');
    unmount();
    if (options.onError) options.onError(reason);
  }

  function html(tag, attributes, parent) {
    var node = document.createElement(tag);
    Object.keys(attributes).forEach(function (k) { node.setAttribute(k, attributes[k]); });
    parent.appendChild(node);
    return node;
  }

  function notifyException(error) {
    if (disposed) return;
    if (!started) {
      fail(error);
      return;
    }
    var reason = String(error && error.message || error || 'Unbekannter Fehler');
    if (notice) {
      notice.textContent = 'Hinweis aus dem Karteneditor: ' + reason;
      notice.hidden = false;
    }
  }

  // What the editor asks of Moodle. It only renders the style sheet (the mount
  // has its own scoped rules) and would show errors in a dialog.
  modules['core/templates'] = {
    prefetchTemplates: function () {},
    renderForPromise: function () { return Promise.resolve({ html: '', js: '' }); },
    replaceNode: function () {}
  };
  modules['core/notification'] = { exception: notifyException, saveCancel: function () {} };
  modules['core/str'] = { get_strings: function () { return Promise.resolve([]); } };

  function styles(state) {
    var colours = state.farben || {}, shown = state.anzeige || {};
    var line = colours.linie || '#ffffff';
    var scope = '#moocp-editor-root';
    return scope + '{display:block;font-family:sans-serif}'
      + scope + ' #learningmap-editor-map svg{display:block;width:100%;max-width:none;height:auto;user-select:none;touch-action:none}'
      + scope + ' .learningmap-place{fill:' + (colours.ort || '#c01c28') + ';stroke:' + line + ';stroke-width:3px;stroke-opacity:'
      + (shown.umrandung_verbergen ? 0 : 1) + ';cursor:move}'
      + scope + ' .learningmap-path{stroke:' + line + ';stroke-width:3px;stroke-linecap:round;fill:none;cursor:pointer'
      + (shown.wege_verbergen ? ';opacity:.5' : '') + '}'
      + scope + ' .learningmap-path:hover{stroke:blue;stroke-width:6px}'
      + scope + ' .learningmap-place:hover{fill:blue}'
      + scope + ' text{fill:' + (colours.text || line) + ';stroke:none;font:20px FreeSans,Arial,sans-serif;cursor:move'
      + (shown.beschriftung === false ? ';display:none' : '') + '}'
      + scope + ' .learningmap-emptyplace{opacity:.5}'
      + scope + ' .learningmap-targetplace{stroke-dasharray:1,1}'
      + scope + ' .learningmap-selected{stroke:green}'
      + scope + ' .learningmap-selected-activity-selector{stroke-dasharray:10}'
      + scope + ' #learningmap-activity-setting{display:none;padding:.5em;border:1px solid;margin:.5em 0}'
      + scope + ' .moocp-editor-notice{margin:.5em 0;padding:.5em .75em;border:1px solid #b42318;border-radius:4px;background:#fef3f2;color:#7a271a}'
      + scope + ' label{display:inline;margin-right:1em}'
      + scope + ' [hidden]{display:none !important}';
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
    // it has loaded, for a new upload, and gets 0 before layout.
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

  function onWindowError(e) {
    if (!started) fail(e && (e.message || e.error) || 'Skriptfehler beim Starten des Karteneditors');
  }

  window.addEventListener('error', onWindowError);
  cleanups.push(function () { window.removeEventListener('error', onWindowError); });

  startupTimer = setTimeout(function () {
    fail('Zeitüberschreitung beim Starten des Karteneditors');
  }, options.timeoutMs || 8000);

  try {
    if (!Array.isArray(options.modules) || !options.modules.length) {
      throw new Error('keine Editormodule vorhanden');
    }
    var state = options.state, height = options.height;
    container.replaceChildren();
    html('style', {}, container).textContent = styles(state);
    notice = html('div', { 'class': 'moocp-editor-notice', role: 'alert', hidden: '' }, container);
    var map = html('div', { id: 'learningmap-editor-map', 'class': 'learningmap-mapcontainer' }, container);
    var panel = html('div', { id: 'learningmap-activity-setting' }, container);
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
    html('div', { id: 'learningmap-advanced-settings', hidden: '' }, container);
    html('p', {}, container).textContent = 'Ziehen: Ort, Beschriftung oder Weg (wird zum Bogen). '
      + 'Doppelklick: auf freie Fläche neuer Ort, auf Ort oder Weg löschen. Neuer Weg: zwei Orte nacheinander '
      + 'anklicken. Rechtsklick auf einen Ort: Name, Start und Ziel.';

    var known = {};
    state.orte.forEach(function (o) {
      known[o.id] = o;
      if (o.ziel) html('option', { value: o.ziel.cmid }, selector).textContent = o.ziel.name;
    });
    var form = drawing(state, options.image, height);
    html('textarea', { id: 'id_svgcode', hidden: '' }, container).value = form.svg;
    html('input', { type: 'hidden', name: 'placestore' }, container).value = form.store;

    var hadDefine = Object.prototype.hasOwnProperty.call(window, 'define');
    var previousDefine = window.define;
    window.define = function (name, dependencies, factory) {
      var exports = {};
      var result = factory.apply(null, dependencies.map(function (d) {
        if (d === 'exports') return exports;
        if (!modules[d]) throw new Error('unknown dependency ' + d);
        return modules[d];
      }));
      modules[name] = result || exports;
    };
    try {
      options.modules.forEach(function (source) {
        if (disposed) return;
        // As a script element, so that no character of the source needs escaping
        // and strict CSP without unsafe-eval stays intact.
        var script = document.createElement('script');
        script.textContent = source;
        container.appendChild(script);
        script.remove();
      });
    } finally {
      if (hadDefine) window.define = previousDefine;
      else delete window.define;
    }
    if (disposed) return { unmount: unmount };

    var editor = modules['mod_learningmap/learningmap'];
    if (!editor || !modules['mod_learningmap/placestore']) throw new Error('the modules did not load');

    Promise.resolve().then(function () { return editor.init(); }).then(function () {
      if (disposed) return;
      var svg = map.querySelector('svg');
      if (!svg) {
        fail('der Karteneditor hat keine Karte erzeugt');
        return;
      }
      started = true;
      if (startupTimer !== null) {
        clearTimeout(startupTimer);
        startupTimer = null;
      }
      window.removeEventListener('error', onWindowError);
      container.setAttribute('data-ready', '');

      var named = null;
      function places() { return placestoreObject().getPlacestore().places; }
      function report() {
        if (!disposed && options.onState) options.onState(read(state, known, height));
      }
      function rename(id, text) {
        if (!id) return;
        ['text', 'title'].forEach(function (tag) {
          var el = document.getElementById(tag + id);
          if (el) el.textContent = text;
        });
      }
      map.addEventListener('contextmenu', function (e) {
        named = e.target.classList.contains('learningmap-place') ? e.target.id : null;
        nameLabel.hidden = !named || !!(known[named] && known[named].ziel);
        if (named) {
          var labelNode = document.getElementById('text' + named);
          name.value = labelNode ? labelNode.textContent : '';
        }
        report();
      });
      name.addEventListener('input', function () {
        rename(named, name.value);
        report();
      });
      var count = places().length;
      // After the editor's own handlers.
      function changed(e) {
        if (disposed) return;
        if (e && (e.type === 'click' || e.type === 'dblclick' || e.type === 'change')
            && e.target && !container.contains(e.target)) {
          return;
        }
        setTimeout(function () {
          if (disposed) return;
          var now = places();
          if (now.length > count) {
            var added = now[now.length - 1].id;
            rename(added, 'Neuer Ort ' + added.slice(1));
            // The editor's own panel for the new place, to name it.
            var addedNode = document.getElementById(added);
            if (addedNode) addedNode.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true }));
            name.select();
          }
          count = now.length;
          report();
        });
      }
      ['click', 'dblclick', 'mouseup', 'touchend', 'change'].forEach(function (type) {
        document.addEventListener(type, changed, true);
        cleanups.push(function () { document.removeEventListener(type, changed, true); });
      });
      // Dragging also ends where the pointer leaves the map.
      svg.addEventListener('mouseleave', changed);
      if (options.onReady) options.onReady();
    }).catch(fail);
  } catch (error) {
    fail(error);
  }

  return { unmount: unmount };
}
