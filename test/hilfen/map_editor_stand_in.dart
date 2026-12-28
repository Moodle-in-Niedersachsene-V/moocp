// The modules of the map editor for tests. moocp ships no copy of the plugin's
// editor, so these are a small stand-in of its own: the same module names, the
// same elements of the form and the same effects of the mouse. With
// MOOCP_LEARNINGMAP_SRC=<mod_learningmap>/amd/build the tests run against the
// real modules instead.
import 'dart:io';

/// The source of [module] ("placestore" or "learningmap"), as Moodle serves it.
String mapEditorSource(String module) {
  final folder = Platform.environment['MOOCP_LEARNINGMAP_SRC'];
  if (folder != null && folder.isNotEmpty) return File('$folder/$module.min.js').readAsStringSync();
  return '${module == 'placestore' ? _placestore : _learningmap}\n//# sourceMappingURL=https://moodle.schule.example/x.map\n';
}

const _placestore = '''
define("mod_learningmap/placestore", ["exports"], function (exports) {
  var store = {
    id: 0, places: [], paths: [], startingplaces: [], targetplaces: [],
    loadJSON: function (json) { Object.assign(this, JSON.parse(json)); },
    getPlacestore: function () {
      return { id: this.id, places: this.places, paths: this.paths,
        startingplaces: this.startingplaces, targetplaces: this.targetplaces };
    }
  };
  exports.default = store;
  return exports.default;
});''';

const _learningmap = '''
define("mod_learningmap/learningmap", ["exports", "mod_learningmap/placestore"], function (exports, placestore) {
  var store = placestore;
  exports.init = async function () {
    var map = document.getElementById("learningmap-editor-map");
    var doc = new DOMParser().parseFromString(document.getElementById("id_svgcode").value, "image/svg+xml");
    var svg = doc.querySelector("svg");
    map.replaceChildren(svg);
    store.loadJSON(document.getElementsByName("placestore")[0].value);
    function node(id) { return document.getElementById(id); }
    function at(e) {
      var m = svg.getScreenCTM();
      return { x: (e.clientX - m.e) / m.a, y: (e.clientY - m.f) / m.d };
    }
    function end(path, place) { return [Number(node(place).getAttribute("cx")), Number(node(place).getAttribute("cy"))]; }
    function redraw(path) {
      var d = node(path.id).getAttribute("d"), bent = /Q (\\S+) ([^\\s,]+)/.exec(d);
      var a = end(path, path.fid), b = end(path, path.sid);
      node(path.id).setAttribute("d", "M " + a.join(" ") + (bent ? " Q " + bent[1] + " " + bent[2] + ", " : " L ") + b.join(" "));
    }
    // A label is held where it was grabbed, like in the plugin.
    var held = null, grab = null;
    svg.addEventListener("mousedown", function (e) {
      e.preventDefault();
      held = e.target.nodeName === "image" ? null : e.target;
      if (held && held.nodeName === "text") {
        var p = at(e), c = held.parentNode.querySelector("circle");
        grab = { x: p.x - c.getAttribute("cx") - held.getAttribute("dx"), y: p.y - c.getAttribute("cy") - held.getAttribute("dy") };
      }
    });
    svg.addEventListener("mousemove", function (e) {
      if (!held) return;
      var p = at(e);
      if (held.nodeName === "circle") {
        held.setAttribute("cx", p.x);
        held.setAttribute("cy", p.y);
        node("text" + held.id).setAttribute("x", p.x);
        node("text" + held.id).setAttribute("y", p.y);
        store.paths.filter(function (w) { return w.fid === held.id || w.sid === held.id; }).forEach(redraw);
      } else if (held.nodeName === "text") {
        var circle = held.parentNode.querySelector("circle");
        held.setAttribute("dx", p.x - grab.x - circle.getAttribute("cx"));
        held.setAttribute("dy", p.y - grab.y - circle.getAttribute("cy"));
      } else {
        var w = store.paths.filter(function (w) { return w.id === held.id; })[0];
        var a = end(w, w.fid), b = end(w, w.sid);
        held.setAttribute("d", "M " + a.join(" ") + " Q " + (2 * p.x - (a[0] + b[0]) / 2) + " "
          + (2 * p.y - (a[1] + b[1]) / 2) + ", " + b.join(" "));
      }
    });
    svg.addEventListener("mouseup", function () { held = null; });
    function el(tag, attributes, parent) {
      var n = document.createElementNS("http://www.w3.org/2000/svg", tag);
      Object.keys(attributes).forEach(function (k) { n.setAttribute(k, attributes[k]); });
      parent.appendChild(n);
      return n;
    }
    map.addEventListener("dblclick", function (e) {
      var target = e.target;
      if (target.classList.contains("learningmap-background-image")) {
        var p = at(e), id = "p" + store.id;
        var link = el("a", { id: "a" + store.id }, node("placesGroup"));
        el("circle", { id: id, cx: p.x, cy: p.y, r: 10, "class": "learningmap-place learningmap-emptyplace" }, link);
        el("title", { id: "title" + id }, link);
        el("text", { id: "text" + id, x: p.x, y: p.y, dx: 15, dy: 15 }, link);
        store.places.push({ id: id, linkId: "a" + store.id, linkedActivity: null });
        store.id++;
      } else if (target.classList.contains("learningmap-place")) {
        store.paths = store.paths.filter(function (w) {
          var touches = w.fid === target.id || w.sid === target.id;
          if (touches) node(w.id).remove();
          return !touches;
        });
        store.places = store.places.filter(function (p) { return p.id !== target.id; });
        store.startingplaces = store.startingplaces.filter(function (p) { return p !== target.id; });
        store.targetplaces = store.targetplaces.filter(function (p) { return p !== target.id; });
        target.parentNode.remove();
      } else if (target.classList.contains("learningmap-path")) {
        store.paths = store.paths.filter(function (w) { return w.id !== target.id; });
        target.remove();
      }
    });
    var first = null;
    map.addEventListener("click", function (e) {
      if (!e.target.classList.contains("learningmap-place")) { first = null; return; }
      if (!first || first === e.target.id) { first = e.target.id; return; }
      var ends = [first, e.target.id].sort(function (a, b) { return a.slice(1) - b.slice(1); });
      var id = "p" + ends[0].slice(1) + "_" + ends[1].slice(1);
      first = null;
      if (node(id)) return;
      store.paths.push({ id: id, fid: ends[0], sid: ends[1] });
      el("path", { id: id, "class": "learningmap-path", d: "M 0 0 L 0 0" }, node("pathsGroup"));
      redraw(store.paths[store.paths.length - 1]);
    });
    map.addEventListener("contextmenu", function (e) {
      e.preventDefault();
      if (!e.target.classList.contains("learningmap-place")) return;
      node("learningmap-activity-setting").style.display = "block";
      node("learningmap-activity-starting").checked = store.startingplaces.indexOf(e.target.id) >= 0;
    });
  };
});''';
