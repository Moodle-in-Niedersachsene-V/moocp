// The delivered versions of the submission block (E51): the script that moocp
// puts into the description of an assignment. What it does and why it may stand
// there: docs/adr/0051-abgabebaustein.md. How moocp finds, recognises and
// replaces it: submission_block.dart.
//
// Rules for a change:
//   - Never edit a delivered version. A change is a new version with a new
//     number; the old text stays in [submissionBlockVersions], otherwise moocp
//     would take a block it delivered itself for free code.
//   - The script has no parameters and no names of a course, an activity or a
//     person: it takes them from the page and so survives copying, backup and
//     transfer of the activity.
//   - It contains nothing Moodle's text filters or its editor react to: no
//     dollar pair, no backslash, no web address, no placeholder brackets
//     (test/submission_block_test.dart checks it).
//   - It never sends a form and never makes a request of its own.
//   - Texts are neutral and address nobody: learners and teachers may see them.

/// All delivered versions by number, each with its markers but without the
/// `<script>` tag around it.
const Map<int, String> submissionBlockVersions = {1: _version1};

/// The number of the version moocp writes.
const int currentSubmissionBlockVersion = 1;

const String _version1 = r'''/* moocp:abgabebaustein:1:anfang */
(function () {
  'use strict';
  if (window.moocpSubmissionBlock) { return; }
  window.moocpSubmissionBlock = 1;

  var PROTOCOL = 1;
  var MARK = 'MOOCP-STAND', FORMAT = '1', MAX_BYTES = 65536;
  var SENTENCE = 'Stand des interaktiven Elements dieser Aufgabe. Bitte nicht verändern.';
  var KEY = 'moocp-abgabe-', CHECK_AFTER = 4000;

  /* Moodle, mod_assign: name of the online text field in the edit form. */
  var FIELD = 'textarea[name="onlinetext_editor[text]"]';
  /* Moodle, mod_assign: class around the table with the own submission. */
  var TABLE = '.submissionstatustable';
  /* Moodle, mod_assign: the button that opens the edit form, a small form or a link. */
  var EDIT = 'form input[name="action"][value="editsubmission"], a[href*="action=editsubmission"]:not([href*="begin="])';

  var place = document.currentScript, frame = null, waiting = false, ready = false, warned = false, told = false;
  var page = null;

  /* CRC-32: detects damage, protects against nothing else. */
  function checksum(text) {
    var crc = -1, i, k;
    for (i = 0; i !== text.length; i += 1) {
      crc ^= text.charCodeAt(i);
      for (k = 0; k !== 8; k += 1) { crc = (crc >>> 1) ^ (crc & 1 ? 0xEDB88320 : 0); }
    }
    return ('0000000' + ((crc ^ -1) >>> 0).toString(16)).slice(-8);
  }

  function encode(state) {
    var bytes = new TextEncoder().encode(state), binary = '', i;
    if (bytes.length > MAX_BYTES) { return null; }
    for (i = 0; i !== bytes.length; i += 1) { binary += String.fromCharCode(bytes[i]); }
    var data = btoa(binary);
    return [MARK, FORMAT, checksum(data), data].join(':');
  }

  /* The state in a token, or null if it is damaged, too large or of another format. */
  function decode(token) {
    var parts = token.split(':');
    if (parts.length !== 4 || parts[0] !== MARK || parts[1] !== FORMAT || checksum(parts[3]) !== parts[2]) { return null; }
    try {
      var binary = atob(parts[3]);
      if (binary === '' || binary.length > MAX_BYTES) { return null; }
      return new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(binary, function (c) { return c.charCodeAt(0); }));
    } catch (e) { return null; }
  }

  /* The table holds a shortened text next to the full one, so a damaged token counts only if there is no valid one. */
  function tokenIn(root) {
    var found = Array.from(root.querySelectorAll('pre'))
      .map(function (pre) { return pre.textContent.trim(); })
      .filter(function (text) { return text.indexOf(MARK + ':') === 0; });
    var valid = found.filter(function (text) { return decode(text) !== null; });
    return { token: valid.length ? valid[0] : null, damaged: found.length > 0 && valid.length === 0 };
  }

  /* What the field holds: nothing, exactly one state of an element, or something else. */
  function inspect(html) {
    var body = new DOMParser().parseFromString(html, 'text/html').body;
    var token = tokenIn(body).token;
    Array.from(body.querySelectorAll('pre, p')).forEach(function (e) {
      var text = e.textContent.trim();
      if ((token !== null && text === token) || text === SENTENCE) { e.remove(); }
    });
    var rest = body.textContent.trim() !== '' || body.querySelector('img, video, audio, iframe, object, table, hr') !== null;
    return { token: token, foreign: rest, empty: token === null && !rest };
  }

  /* Moodle, editor_tiny: the running editor of the field, if there is one. */
  function editorOf(area) { return window.tinyMCE ? window.tinyMCE.get(area.id) : null; }

  function readField(area) {
    var editor = editorOf(area);
    return editor && editor.initialized ? editor.getContent() : area.value;
  }

  function writeField(area, token) {
    var html = '<p>' + SENTENCE + '</p><pre>' + token + '</pre>', editor = editorOf(area);
    area.value = html;
    if (editor && editor.initialized) { editor.setContent(html); }
    else if (editor) { editor.once('init', function () { editor.setContent(html); }); }
    setTimeout(function () {
      if (inspect(readField(area)).token !== token) { warn(); }
    }, CHECK_AFTER);
  }

  function show(kind, text) {
    var box = document.createElement('div'), at = frame || place;
    box.className = 'alert ' + kind;
    box.setAttribute('role', 'alert');
    box.textContent = text;
    at.parentNode.insertBefore(box, at);
  }

  function warn(text) {
    if (warned) { return; }
    warned = true;
    show('alert-warning', text || 'Das Abgeben aus dem Element funktioniert hier nicht. Bitte den Stand im Element ' +
      'als Datei speichern oder kopieren und von Hand über Moodles Abgabeformular abgeben.');
  }

  /* The state on its way to the form: kept in this tab only, for this activity and person. */
  function keyOf(ids) { return KEY + ids.contextInstanceId + '-' + ids.userId; }

  function kept() {
    try {
      var entry = JSON.parse(sessionStorage.getItem(page.key));
      return entry && typeof entry.token === 'string' && decode(entry.token) !== null ? entry : null;
    } catch (e) { return null; }
  }

  function keep(token, before) {
    try {
      sessionStorage.setItem(page.key, JSON.stringify({ token: token, before: before }));
      return true;
    } catch (e) { return false; }
  }

  function forget() { try { sessionStorage.removeItem(page.key); } catch (e) { return; } }

  /* Shared computers: nothing of another person stays in this tab. */
  function forgetOthers(userId) {
    try {
      Object.keys(sessionStorage).forEach(function (key) {
        if (key.indexOf(KEY) === 0 && key.split('-').pop() !== String(userId)) { sessionStorage.removeItem(key); }
      });
    } catch (e) { return; }
  }

  function openEditPage() {
    var query = new URLSearchParams();
    query.set('id', page.cmid);
    query.set('action', 'editsubmission');
    location.assign(location.pathname + '?' + query.toString());
  }

  /* The edit form: brings the kept state into the field, before the editor starts. */
  function startEditPage() {
    var entry = kept(), field = inspect(readField(page.area)), token = field.token;
    page.canSubmit = true;
    if (entry && (field.token !== entry.token || field.foreign)) {
      token = entry.token;
      if (field.empty || (!field.foreign && field.token === entry.before) || mayReplace()) {
        writeField(page.area, entry.token);
        entered();
      }
    } else if (entry) { entered(); }
    page.state = token === null ? null : decode(token);
  }

  function mayReplace() {
    return window.confirm('Im Abgabefeld steht schon etwas anderes. Durch den Stand des Elements ersetzen?');
  }

  function entered() {
    if (told) { return; }
    told = true;
    show('alert-info', 'Der Stand des Elements steht im Abgabefeld, ist aber noch nicht gespeichert. ' +
      'Gespeichert und abgegeben wird mit den Knöpfen von Moodle.');
  }

  /* The assignment page: the saved state wins, unless a newer one was entered and never saved. */
  function startViewPage() {
    var entry = kept(), saved = page.table ? tokenIn(page.table) : { token: null, damaged: false };
    var token = saved.token;
    page.saved = saved.token;
    page.canSubmit = page.table !== null && page.edit;
    page.damaged = saved.damaged;
    if (entry && entry.token !== saved.token && entry.before === saved.token) { token = entry.token; }
    else if (entry) { forget(); }
    page.state = token === null ? null : decode(token);
  }

  function start() {
    try { look(); } catch (e) { page = { known: false, broken: true }; }
    ready = true;
    if (waiting) { answer(); }
  }

  /* Which page this is shows in the field, the table and the button, never in a text or a version. */
  function look() {
    var ids = window.M && window.M.cfg ? window.M.cfg : {}; /* Moodle: the page's own ids. */
    var query = new URLSearchParams(location.search);
    page = {
      cmid: ids.contextInstanceId, key: keyOf(ids), state: null, canSubmit: false, saved: null, damaged: false,
      area: document.querySelector(FIELD), table: document.querySelector(TABLE), edit: document.querySelector(EDIT) !== null
    };
    page.known = Boolean(page.area || page.table || page.edit);
    /* Someone edits the submission of another person: not the business of the element. */
    if (query.get('userid') && query.get('userid') !== String(ids.userId)) { page.known = false; return; }
    if (!ids.contextInstanceId || !ids.userId) { page.broken = page.known; page.known = false; }
    else {
      forgetOthers(ids.userId);
      if (page.area) { startEditPage(); }
      else if (page.known) { startViewPage(); page.broken = page.edit && !page.table; }
      else { page.broken = query.get('action') === 'editsubmission' && kept() !== null; }
    }
  }

  function answer() {
    if (page.broken) { warn(); }
    if (page.damaged) {
      warn('Der gespeicherte Stand des Elements ist beschädigt und wurde nicht geladen. In der Abgabe wurde nichts verändert.');
    }
    if (!page.known) { return; }
    /* The sandboxed frame has no origin that could be named here; the message goes to this one frame only. */
    frame.contentWindow.postMessage(
      { moocpSubmission: PROTOCOL, type: 'load', state: page.state, canSubmit: page.canSubmit }, '*');
  }

  function submit(state) {
    if (!page || !page.known || !page.canSubmit) { return; }
    var token = encode(state);
    if (token === null) { warn('Der Stand des Elements ist zu groß für das Abgabefeld. Es wurde nichts eingetragen.'); return; }
    if (!page.area) {
      if (keep(token, page.saved)) { openEditPage(); } else { warn(); }
      return;
    }
    var field = inspect(readField(page.area));
    if (field.foreign && !mayReplace()) { return; }
    keep(token, field.token);
    writeField(page.area, token);
    page.state = state;
    entered();
  }

  /* Only the first sandboxed frame of the description that registers, never one inside a submission or a form. */
  function isElement(source) {
    if (frame) { return frame.contentWindow === source; }
    frame = Array.from(document.querySelectorAll('iframe[sandbox="allow-scripts"]')).filter(function (f) {
      return f.contentWindow === source && !f.closest(TABLE + ', form');
    })[0] || null;
    return frame !== null;
  }

  window.addEventListener('message', function (event) {
    var data = event.data;
    if (!data || typeof data !== 'object' || data.moocpSubmission !== PROTOCOL) { return; }
    if (data.type === 'register' && isElement(event.source)) {
      if (ready) { answer(); } else { waiting = true; }
    } else if (data.type === 'submit' && frame && frame.contentWindow === event.source) {
      if (typeof data.state === 'string' && data.state !== '') { submit(data.state); }
    }
  });

  if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', start); } else { start(); }
})();
/* moocp:abgabebaustein:ende */''';
