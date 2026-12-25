// The delivered versions of the submission block (E52): the script that moocp
// puts into the description of an assignment. What it does and why it may stand
// there: docs/adr/0052-abgabebaustein.md. How moocp finds, recognises and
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
const Map<int, String> submissionBlockVersions = {1: _version1, 2: _version2, 3: _version3};

/// The number of the version moocp writes.
const int currentSubmissionBlockVersion = 3;

/// A Moodle on which a version of the block was run through: the [branch] as
/// `4.5` or `5.1`, never the point release, and the [theme] as `M.cfg.theme`
/// names it.
typedef TestedInstance = ({String branch, String theme});

/// Where each version was tested in full. A new test is one more entry here;
/// outside the list moocp adds a note and never refuses. An untested version
/// has no entry.
const Map<int, List<TestedInstance>> submissionBlockTestedWith = {
  1: [(branch: '5.1', theme: 'boost')],
};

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
  /* Moodle, mod_assign: hidden field that marks the edit form, and the one with the person it belongs to. */
  var FORM = 'form input[name="action"][value="savesubmission"]', PERSON = 'input[name="userid"]';
  /* Moodle, mod_assign: class around the table with the own submission, and part of the class of its online text. */
  var TABLE = '.submissionstatustable', TEXT = '[class*="assignsubmission_onlinetext_"]';
  /* Moodle, mod_assign: the button that opens the edit form, a small form or a link. */
  var EDIT = 'form input[name="action"][value="editsubmission"], a[href*="action=editsubmission"]:not([href*="begin="])';
  /* Moodle, mod_assign: what stands on the page only if the edit button does as well. */
  var BESIDE_EDIT = 'input[name="action"][value="submit"], input[name="action"][value="removesubmissionconfirm"], ' +
    'input[name="action"][value="editprevioussubmission"], a[href*="action=editsubmission"]';
  /* Moodle, format_text: class around each formatted text, so also around the description. */
  var DESCRIPTION = '.no-overflow';

  var place = document.currentScript, box = place.closest(DESCRIPTION) || place.parentElement;
  var page = null, frame = null, ready = false, waiting = false, conflict = false, navigating = false, asking = false;
  var refused = null, written = null, timer = 0, hooked = false, shown = {};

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
  function tokenIn(root, within) {
    var found = Array.from(root.querySelectorAll(within + 'pre'))
      .map(function (pre) { return pre.textContent.trim(); })
      .filter(function (text) { return text.indexOf(MARK + ':') === 0; });
    var valid = found.filter(function (text) { return decode(text) !== null; });
    return { token: valid.length ? valid[0] : null, damaged: found.length > 0 && valid.length === 0 };
  }

  /* What the field holds: nothing, exactly one state of an element, or something else. */
  function inspect(html) {
    var body = new DOMParser().parseFromString(html, 'text/html').body, found = tokenIn(body, ''), token = found.token;
    Array.from(body.querySelectorAll('pre, p')).forEach(function (e) {
      var text = e.textContent.trim();
      if ((token !== null && text === token) || text === SENTENCE) { e.remove(); }
    });
    var rest = body.textContent.trim() !== '' || body.querySelector('img, video, audio, iframe, object, table, hr') !== null;
    return { token: token, damaged: found.damaged, foreign: rest, empty: token === null && !rest };
  }

  /* Moodle, editor_tiny: the running editor of the field, if there is one. */
  function editorOf(area) { return window.tinyMCE ? window.tinyMCE.get(area.id) : null; }

  function readField() {
    var editor = editorOf(page.area);
    return editor && editor.initialized ? editor.getContent() : page.area.value;
  }

  function writeField(token) {
    var editor = editorOf(page.area);
    written = token;
    page.area.value = '<p>' + SENTENCE + '</p><pre>' + token + '</pre>';
    if (editor && editor.initialized) { editor.setContent(page.area.value); }
    else if (editor && !hooked) {
      hooked = true;
      editor.once('init', function () {
        editor.setContent('<p>' + SENTENCE + '</p><pre>' + written + '</pre>');
        verify();
      });
    }
    verify();
  }

  /* One check only, for the last state written: an older one would take a newer state for a loss. It cannot tell
     whether an editor or the learner has replaced the state: whoever overwrites it within these seconds gets a
     warning too many, and nothing is changed. */
  function verify() {
    clearTimeout(timer);
    timer = setTimeout(function () {
      if (inspect(readField()).token !== written) { warn(); }
    }, CHECK_AFTER);
  }

  /* The frames of this description that may talk to this block: the same strict sandbox that moocp demands, never
     one inside a submission or a form. */
  function frames() {
    return Array.from(box.querySelectorAll('iframe[sandbox]')).filter(function (f) {
      return f.sandbox.length === 1 && f.sandbox.contains('allow-scripts') && !f.closest(TABLE + ', form');
    });
  }

  /* Each text once, above the element, also while it has not registered yet. */
  function show(kind, text) {
    if (shown[text]) { return; }
    shown[text] = true;
    var note = document.createElement('div'), at = frame || frames()[0] || place;
    note.className = 'alert ' + kind;
    note.setAttribute('role', 'alert');
    note.textContent = text;
    at.parentNode.insertBefore(note, at);
  }

  function warn(text) {
    show('alert-warning', text || 'Das Abgeben aus dem Element funktioniert hier nicht. Bitte den Stand im Element ' +
      'als Datei speichern oder kopieren und von Hand über Moodles Abgabeformular abgeben.');
  }

  function entered() {
    show('alert-info', 'Der Stand des Elements steht im Abgabefeld, ist aber noch nicht gespeichert. ' +
      'Gespeichert und abgegeben wird mit den Knöpfen von Moodle.');
  }

  /* The state on its way to the form: kept in this tab only, for this activity and person. */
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
    navigating = true;
    location.assign(location.pathname + '?' + query.toString());
  }

  /* Whether other content of the field may go. A refusal holds for this state; messages sent meanwhile are dropped. */
  function mayReplace(token) {
    asking = true;
    var yes = window.confirm('Im Abgabefeld steht schon etwas anderes. Durch den Stand des Elements ersetzen?');
    setTimeout(function () { asking = false; }, 500);
    if (!yes) {
      refused = token;
      show('alert-info', 'Das Abgabefeld wurde nicht verändert. Soll der Stand des Elements doch hinein: ' +
        'das Feld leeren und im Element noch einmal abgeben.');
    }
    return yes;
  }

  /* The edit form: brings the kept state into the field, before the editor starts. */
  function startEditPage() {
    /* As the server sent it, whatever the browser or this block puts there later. */
    page.saved = inspect(page.area.defaultValue).token;
    page.canSubmit = true;
    var entry = kept(), field = inspect(readField()), token = field.token;
    if (entry && entry.token === page.saved) { forget(); entry = null; }
    if (entry) {
      token = entry.token;
      if (field.token === token && !field.foreign) { entered(); }
      else if (field.empty || (!field.foreign && field.token === entry.before) || mayReplace(token)) {
        writeField(token);
        entered();
      }
    } else { page.damaged = field.damaged; }
    page.state = token === null ? null : decode(token);
  }

  /* The assignment page: shows what is saved and nothing else, so that it never differs from what Moodle hands in. */
  function startViewPage() {
    var saved = page.table ? tokenIn(page.table, TEXT + ' ') : { token: null, damaged: false };
    forget();
    page.saved = saved.token;
    page.canSubmit = page.table !== null && page.edit;
    page.damaged = saved.damaged;
    page.state = saved.token === null ? null : decode(saved.token);
    page.broken = page.edit ? !page.table : document.querySelector(BESIDE_EDIT) !== null;
  }

  function start() {
    try { look(); } catch (e) { page = { known: false, broken: true }; }
    ready = true;
    if (waiting) { answer(); }
  }

  /* Which page this is shows in the field, the table and the button, never in a text or a version. */
  function look() {
    var ids = window.M && window.M.cfg ? window.M.cfg : {}; /* Moodle: the page's own ids. */
    var query = new URLSearchParams(location.search), mark = document.querySelector(FORM);
    var area = document.querySelector(FIELD), form = area ? area.closest('form') : (mark ? mark.closest('form') : null);
    var editing = form !== null || query.get('action') === 'editsubmission';
    page = {
      cmid: ids.contextInstanceId, key: KEY + ids.contextInstanceId + '-' + ids.userId, state: null, saved: null,
      canSubmit: false, damaged: false, broken: false,
      area: area, table: document.querySelector(TABLE), edit: document.querySelector(EDIT) !== null
    };
    page.known = Boolean(area || page.table || page.edit);
    if (!ids.contextInstanceId || !ids.userId) { page.broken = page.known || editing; page.known = false; return; }
    /* Someone edits the submission of another person: not the business of the element. */
    var person = form ? form.querySelector(PERSON) : null, asked = query.get('userid');
    if ((asked && asked !== '0' && asked !== String(ids.userId)) || (person && person.value !== String(ids.userId))) {
      page.known = false;
      return;
    }
    forgetOthers(ids.userId);
    if (editing && (!area || !person)) { page.known = false; page.broken = true; }
    else if (area) { startEditPage(); }
    else if (page.known) { startViewPage(); }
  }

  function send(state, canSubmit) {
    /* The sandboxed frame has no origin that could be named here; the message goes to this one frame only. */
    frame.contentWindow.postMessage({ moocpSubmission: PROTOCOL, type: 'load', state: state, canSubmit: canSubmit }, '*');
  }

  function answer() {
    if (page.broken) { warn(); }
    if (page.damaged) {
      warn('Der gespeicherte Stand des Elements ist beschädigt und wurde nicht geladen. In der Abgabe wurde nichts verändert.');
    }
    if (!page.known) { return; }
    if (conflict) {
      warn('In der Beschreibung wollen mehrere Elemente abgeben. Aus keinem davon wird etwas eingetragen. ' +
        'Bitte den Stand von Hand über Moodles Abgabeformular abgeben.');
      send(null, false);
      return;
    }
    send(page.state, page.canSubmit && Boolean(navigator.userActivation));
  }

  function submit(state) {
    /* Only right after the learner has clicked or typed: a click in the frame counts for this page as well. */
    if (!navigator.userActivation || !navigator.userActivation.isActive) { return; }
    if (conflict || navigating || asking || !ready || !page.known || !page.canSubmit) { return; }
    var token = encode(state);
    if (token === null) { warn('Der Stand des Elements ist zu groß für das Abgabefeld. Es wurde nichts eingetragen.'); return; }
    if (!page.area) {
      if (keep(token, page.saved)) { openEditPage(); } else { warn(); }
      return;
    }
    var field = inspect(readField());
    /* A refusal holds as long as anything stands in the field, a valid state as well. */
    if ((refused === token && !field.empty) || (field.foreign && !mayReplace(token))) { return; }
    refused = null;
    keep(token, page.saved);
    writeField(token);
    page.state = state;
    entered();
  }

  /* A second frame that registers ends the exchange: nothing says which of them the submission belongs to. */
  function register(source) {
    var found = frames().filter(function (f) { return f.contentWindow === source; })[0];
    if (!found) { return; }
    if (frame && found !== frame) { conflict = true; }
    frame = frame || found;
    if (ready) { answer(); } else { waiting = true; }
  }

  window.addEventListener('message', function (event) {
    var data = event.data;
    if (!data || typeof data !== 'object' || data.moocpSubmission !== PROTOCOL) { return; }
    if (data.type === 'register') { register(event.source); }
    else if (data.type === 'submit' && frame && frame.contentWindow === event.source) {
      if (typeof data.state === 'string' && data.state !== '') { submit(data.state); }
    }
  });

  /* Back from the edit form to a page the browser had set aside: as if it was loaded anew. */
  window.addEventListener('pageshow', function (event) {
    if (!event.persisted) { return; }
    navigating = false;
    if (ready && page.known && !page.area) { forget(); }
  });

  if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', start); } else { start(); }
})();
/* moocp:abgabebaustein:ende */''';

const String _version2 = r'''/* moocp:abgabebaustein:2:anfang */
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
  /* Moodle, mod_assign: hidden field that marks the edit form, and the one with the person it belongs to. */
  var FORM = 'form input[name="action"][value="savesubmission"]', PERSON = 'input[name="userid"]';
  /* Moodle, mod_assign: class around the table with the own submission, and part of the class of its online text. */
  var TABLE = '.submissionstatustable', TEXT = '[class*="assignsubmission_onlinetext_"]';
  /* Moodle, mod_assign: the button that opens the edit form, a small form or a link. */
  var EDIT = 'form input[name="action"][value="editsubmission"], a[href*="action=editsubmission"]:not([href*="begin="])';
  /* Moodle, mod_assign: what stands on the page only if the edit button does as well. */
  var BESIDE_EDIT = 'input[name="action"][value="submit"], input[name="action"][value="removesubmissionconfirm"], ' +
    'input[name="action"][value="editprevioussubmission"], a[href*="action=editsubmission"]';
  /* Moodle, formslib add_action_buttons: the button of the edit form that saves. */
  var SAVE = 'input[name="submitbutton"], button[name="submitbutton"]';
  /* The first move of the person after the block has scrolled, or leaving the window. */
  var MOVES = ['wheel', 'touchstart', 'mousedown', 'keydown', 'blur'];
  /* Moodle, format_text: class around each formatted text, so also around the description. */
  var DESCRIPTION = '.no-overflow';

  var place = document.currentScript, box = place.closest(DESCRIPTION) || place.parentElement;
  var page = null, frame = null, ready = false, waiting = false, conflict = false, navigating = false, asking = false;
  var refused = null, written = null, timer = 0, hooked = false, shown = {};
  var open = false, leaving = 0, endReveal = null;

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
  function tokenIn(root, within) {
    var found = Array.from(root.querySelectorAll(within + 'pre'))
      .map(function (pre) { return pre.textContent.trim(); })
      .filter(function (text) { return text.indexOf(MARK + ':') === 0; });
    var valid = found.filter(function (text) { return decode(text) !== null; });
    return { token: valid.length ? valid[0] : null, damaged: found.length > 0 && valid.length === 0 };
  }

  /* What the field holds: nothing, exactly one state of an element, or something else. */
  function inspect(html) {
    var body = new DOMParser().parseFromString(html, 'text/html').body, found = tokenIn(body, ''), token = found.token;
    Array.from(body.querySelectorAll('pre, p')).forEach(function (e) {
      var text = e.textContent.trim();
      if ((token !== null && text === token) || text === SENTENCE) { e.remove(); }
    });
    var rest = body.textContent.trim() !== '' || body.querySelector('img, video, audio, iframe, object, table, hr') !== null;
    return { token: token, damaged: found.damaged, foreign: rest, empty: token === null && !rest };
  }

  /* Moodle, editor_tiny: the running editor of the field, if there is one. */
  function editorOf(area) { return window.tinyMCE ? window.tinyMCE.get(area.id) : null; }

  function readField() {
    var editor = editorOf(page.area);
    return editor && editor.initialized ? editor.getContent() : page.area.value;
  }

  function writeField(token) {
    var editor = editorOf(page.area);
    written = token;
    page.area.value = '<p>' + SENTENCE + '</p><pre>' + token + '</pre>';
    if (editor && editor.initialized) { editor.setContent(page.area.value); }
    else if (editor && !hooked) {
      hooked = true;
      editor.once('init', function () {
        editor.setContent('<p>' + SENTENCE + '</p><pre>' + written + '</pre>');
        verify();
      });
    }
    verify();
  }

  /* One check only, for the last state written: an older one would take a newer state for a loss. It cannot tell
     whether an editor or the learner has replaced the state: whoever overwrites it within these seconds gets a
     warning too many, and nothing is changed. */
  function verify() {
    clearTimeout(timer);
    timer = setTimeout(function () {
      if (inspect(readField()).token !== written) { warn(); }
    }, CHECK_AFTER);
  }

  /* The frames of this description that may talk to this block: the same strict sandbox that moocp demands, never
     one inside a submission or a form. */
  function frames() {
    return Array.from(box.querySelectorAll('iframe[sandbox]')).filter(function (f) {
      return f.sandbox.length === 1 && f.sandbox.contains('allow-scripts') && !f.closest(TABLE + ', form');
    });
  }

  /* Each text once, in front of [before], else above the element, also while it has not registered yet. */
  function show(kind, text, before) {
    if (shown[text]) { return; }
    shown[text] = true;
    var note = document.createElement('div'), at = before || frame || frames()[0] || place;
    note.className = 'alert ' + kind;
    note.setAttribute('role', 'alert');
    note.textContent = text;
    at.parentNode.insertBefore(note, at);
  }

  function warn(text) {
    show('alert-warning', text || 'Das Abgeben aus dem Element funktioniert hier nicht. Bitte den Stand im Element ' +
      'als Datei speichern oder kopieren und von Hand über Moodles Abgabeformular abgeben.');
  }

  /* Scrolls to the button and keeps it in view while the editor and the element still change the height of the page;
     the first move of the person ends that. */
  function reveal(button) {
    function to() { button.scrollIntoView({ block: 'center' }); }
    /* Only one at a time: each further state would otherwise add its own. */
    if (endReveal) { endReveal(); }
    to();
    if (!window.ResizeObserver) { return; }
    var observer = new ResizeObserver(to), end = setTimeout(stop, CHECK_AFTER);
    function stop() {
      clearTimeout(end);
      observer.disconnect();
      MOVES.forEach(function (name) { window.removeEventListener(name, stop); });
      endReveal = null;
    }
    endReveal = stop;
    observer.observe(document.body);
    MOVES.forEach(function (name) { window.addEventListener(name, stop); });
  }

  /* Says where the state is saved, at that button and with its own label; the block never presses it. */
  function entered() {
    var button = page.area.closest('form').querySelector(SAVE);
    if (!button) {
      show('alert-info', 'Der Stand des Elements steht im Abgabefeld, ist aber noch nicht gespeichert. ' +
        'Gespeichert und abgegeben wird mit den Knöpfen von Moodle.');
      return;
    }
    show('alert-info', 'Der Stand des Elements ist eingetragen, aber noch nicht gespeichert. Zum Speichern jetzt hier „' +
      (button.value || button.textContent).trim() + '“ drücken.', button.closest('[data-groupname], .fitem') || button);
    reveal(button);
  }

  /* The browser asks before the page is left while the element has changes that are not handed in. */
  function ask(event) {
    /* Only where the element was told it can hand in (answer). */
    if (!page || !page.known || !page.canSubmit || !navigator.userActivation) { return; }
    event.preventDefault();
    event.returnValue = '';
  }

  /* A listener of its own: Moodle's check for changed forms keeps working beside it. */
  function arm(value) {
    if (value) { window.addEventListener('beforeunload', ask); }
    else { window.removeEventListener('beforeunload', ask); }
  }

  /* What the element says. Not asked while the block itself leaves for the edit form: the state is on its way. */
  function setOpen(value) {
    open = value;
    arm(value && !navigating);
  }

  /* The state on its way to the form: kept in this tab only, for this activity and person. */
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
    navigating = true;
    arm(false);
    clearTimeout(leaving);
    location.assign(location.pathname + '?' + query.toString());
    /* If the page is still here after a while, the way was stopped, by the person or the browser. Then the block takes
       messages again. A page that merely loads slowly has passed the question about leaving already. */
    leaving = setTimeout(function () {
      navigating = false;
      arm(open);
    }, CHECK_AFTER);
  }

  /* Whether other content of the field may go. A refusal holds for this state; messages sent meanwhile are dropped. */
  function mayReplace(token) {
    asking = true;
    var yes = window.confirm('Im Abgabefeld steht schon etwas anderes. Durch den Stand des Elements ersetzen?');
    setTimeout(function () { asking = false; }, 500);
    if (!yes) {
      refused = token;
      show('alert-info', 'Das Abgabefeld wurde nicht verändert. Soll der Stand des Elements doch hinein: ' +
        'das Feld leeren und im Element noch einmal abgeben.');
    }
    return yes;
  }

  /* The edit form: brings the kept state into the field, before the editor starts. */
  function startEditPage() {
    /* As the server sent it, whatever the browser or this block puts there later. */
    page.saved = inspect(page.area.defaultValue).token;
    page.canSubmit = true;
    var entry = kept(), field = inspect(readField()), token = field.token;
    if (entry && entry.token === page.saved) { forget(); entry = null; }
    if (entry) {
      token = entry.token;
      if (field.token === token && !field.foreign) { entered(); }
      else if (field.empty || (!field.foreign && field.token === entry.before) || mayReplace(token)) {
        writeField(token);
        entered();
      }
    } else { page.damaged = field.damaged; }
    page.state = token === null ? null : decode(token);
  }

  /* The assignment page: shows what is saved and nothing else, so that it never differs from what Moodle hands in. */
  function startViewPage() {
    var saved = page.table ? tokenIn(page.table, TEXT + ' ') : { token: null, damaged: false };
    forget();
    page.saved = saved.token;
    page.canSubmit = page.table !== null && page.edit;
    page.damaged = saved.damaged;
    page.state = saved.token === null ? null : decode(saved.token);
    page.broken = page.edit ? !page.table : document.querySelector(BESIDE_EDIT) !== null;
  }

  function start() {
    try { look(); } catch (e) { page = { known: false, broken: true }; }
    ready = true;
    if (waiting) { answer(); }
  }

  /* Which page this is shows in the field, the table and the button, never in a text or a version. */
  function look() {
    var ids = window.M && window.M.cfg ? window.M.cfg : {}; /* Moodle: the page's own ids. */
    var query = new URLSearchParams(location.search), mark = document.querySelector(FORM);
    var area = document.querySelector(FIELD), form = area ? area.closest('form') : (mark ? mark.closest('form') : null);
    var editing = form !== null || query.get('action') === 'editsubmission';
    page = {
      cmid: ids.contextInstanceId, key: KEY + ids.contextInstanceId + '-' + ids.userId, state: null, saved: null,
      canSubmit: false, damaged: false, broken: false,
      area: area, table: document.querySelector(TABLE), edit: document.querySelector(EDIT) !== null
    };
    page.known = Boolean(area || page.table || page.edit);
    if (!ids.contextInstanceId || !ids.userId) { page.broken = page.known || editing; page.known = false; return; }
    /* Someone edits the submission of another person: not the business of the element. */
    var person = form ? form.querySelector(PERSON) : null, asked = query.get('userid');
    if ((asked && asked !== '0' && asked !== String(ids.userId)) || (person && person.value !== String(ids.userId))) {
      page.known = false;
      return;
    }
    forgetOthers(ids.userId);
    if (editing && (!area || !person)) { page.known = false; page.broken = true; }
    else if (area) { startEditPage(); }
    else if (page.known) { startViewPage(); }
  }

  function send(state, canSubmit) {
    /* The sandboxed frame has no origin that could be named here; the message goes to this one frame only. */
    frame.contentWindow.postMessage({ moocpSubmission: PROTOCOL, type: 'load', state: state, canSubmit: canSubmit }, '*');
  }

  function answer() {
    if (page.broken) { warn(); }
    if (page.damaged) {
      warn('Der gespeicherte Stand des Elements ist beschädigt und wurde nicht geladen. In der Abgabe wurde nichts verändert.');
    }
    if (!page.known) { return; }
    if (conflict) {
      warn('In der Beschreibung wollen mehrere Elemente abgeben. Aus keinem davon wird etwas eingetragen. ' +
        'Bitte den Stand von Hand über Moodles Abgabeformular abgeben.');
      send(null, false);
      return;
    }
    send(page.state, page.canSubmit && Boolean(navigator.userActivation));
  }

  function submit(state) {
    /* Only right after the learner has clicked or typed: a click in the frame counts for this page as well. */
    if (!navigator.userActivation || !navigator.userActivation.isActive) { return; }
    if (conflict || navigating || asking || !ready || !page.known || !page.canSubmit) { return; }
    var token = encode(state);
    if (token === null) { warn('Der Stand des Elements ist zu groß für das Abgabefeld. Es wurde nichts eingetragen.'); return; }
    if (!page.area) {
      if (keep(token, page.saved)) { openEditPage(); } else { warn(); }
      return;
    }
    var field = inspect(readField());
    /* A refusal holds as long as anything stands in the field, a valid state as well. */
    if ((refused === token && !field.empty) || (field.foreign && !mayReplace(token))) { return; }
    refused = null;
    keep(token, page.saved);
    writeField(token);
    setOpen(false);
    page.state = state;
    entered();
  }

  /* A second frame that registers ends the exchange: nothing says which of them the submission belongs to. */
  function register(source) {
    var found = frames().filter(function (f) { return f.contentWindow === source; })[0];
    if (!found) { return; }
    /* With two elements nothing is taken, so nothing can be open either. */
    if (frame && found !== frame) { conflict = true; setOpen(false); }
    frame = frame || found;
    if (ready) { answer(); } else { waiting = true; }
  }

  window.addEventListener('message', function (event) {
    var data = event.data;
    if (!data || typeof data !== 'object' || data.moocpSubmission !== PROTOCOL) { return; }
    if (data.type === 'register') { register(event.source); }
    else if (data.type === 'submit' && frame && frame.contentWindow === event.source) {
      if (typeof data.state === 'string' && data.state !== '') { submit(data.state); }
    } else if (data.type === 'changes' && frame && frame.contentWindow === event.source) {
      if (typeof data.open === 'boolean' && !conflict) { setOpen(data.open); }
    }
  });

  /* Back from the edit form to a page the browser had set aside: as if it was loaded anew. */
  window.addEventListener('pageshow', function (event) {
    if (!event.persisted) { return; }
    navigating = false;
    clearTimeout(leaving);
    if (ready && page.known && !page.area) { forget(); }
  });

  if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', start); } else { start(); }
})();
/* moocp:abgabebaustein:ende */''';

const String _version3 = r'''/* moocp:abgabebaustein:3:anfang */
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
  /* Moodle, mod_assign: hidden field that marks the edit form, and the one with the person it belongs to. */
  var FORM = 'form input[name="action"][value="savesubmission"]', PERSON = 'input[name="userid"]';
  /* Moodle, mod_assign: class around the table with the own submission, and part of the class of its online text. */
  var TABLE = '.submissionstatustable', TEXT = '[class*="assignsubmission_onlinetext_"]';
  /* Moodle, mod_assign: the button that opens the edit form, a small form or a link. */
  var EDIT = 'form input[name="action"][value="editsubmission"], a[href*="action=editsubmission"]:not([href*="begin="])';
  /* Moodle, mod_assign: what stands on the page only if the edit button does as well. */
  var BESIDE_EDIT = 'input[name="action"][value="submit"], input[name="action"][value="removesubmissionconfirm"], ' +
    'input[name="action"][value="editprevioussubmission"], a[href*="action=editsubmission"]';
  /* Moodle, formslib add_action_buttons: the button of the edit form that saves. */
  var SAVE = 'input[name="submitbutton"], button[name="submitbutton"]';
  /* The first move of the person after the block has scrolled, or leaving the window. */
  var MOVES = ['wheel', 'touchstart', 'mousedown', 'keydown', 'blur'];
  /* Moodle, format_text: class around each formatted text, so also around the description. */
  var DESCRIPTION = '.no-overflow';

  var place = document.currentScript, box = place.closest(DESCRIPTION) || place.parentElement;
  var page = null, frame = null, ready = false, waiting = false, conflict = false, navigating = false, asking = false;
  var refused = null, written = null, timer = 0, hooked = false, shown = {};
  var open = false, leaving = 0, endReveal = null;
  /* The save button and the note at it while the hint over the element is due, and that hint while it is on the page. */
  var unsaved = null, hint = null;
  /* The note that says the state is entered, at the save button or else above the element, and the watch over the field
     while it is on the page: it outlasts the hint over the element. */
  var said = null, watching = 0;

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
  function tokenIn(root, within) {
    var found = Array.from(root.querySelectorAll(within + 'pre'))
      .map(function (pre) { return pre.textContent.trim(); })
      .filter(function (text) { return text.indexOf(MARK + ':') === 0; });
    var valid = found.filter(function (text) { return decode(text) !== null; });
    return { token: valid.length ? valid[0] : null, damaged: found.length > 0 && valid.length === 0 };
  }

  /* What the field holds: nothing, exactly one state of an element, or something else. */
  function inspect(html) {
    var body = new DOMParser().parseFromString(html, 'text/html').body, found = tokenIn(body, ''), token = found.token;
    Array.from(body.querySelectorAll('pre, p')).forEach(function (e) {
      var text = e.textContent.trim();
      if ((token !== null && text === token) || text === SENTENCE) { e.remove(); }
    });
    var rest = body.textContent.trim() !== '' || body.querySelector('img, video, audio, iframe, object, table, hr') !== null;
    return { token: token, damaged: found.damaged, foreign: rest, empty: token === null && !rest };
  }

  /* Moodle, editor_tiny: the running editor of the field, if there is one. */
  function editorOf(area) { return window.tinyMCE ? window.tinyMCE.get(area.id) : null; }

  function readField() {
    var editor = editorOf(page.area);
    return editor && editor.initialized ? editor.getContent() : page.area.value;
  }

  function writeField(token) {
    var editor = editorOf(page.area);
    written = token;
    page.area.value = '<p>' + SENTENCE + '</p><pre>' + token + '</pre>';
    if (editor && editor.initialized) { editor.setContent(page.area.value); }
    else if (editor && !hooked) {
      hooked = true;
      editor.once('init', function () {
        editor.setContent('<p>' + SENTENCE + '</p><pre>' + written + '</pre>');
        verify();
      });
    }
    verify();
  }

  /* One check only, for the last state written: an older one would take a newer state for a loss. It cannot tell
     whether an editor or the learner has replaced the state: whoever overwrites it within these seconds gets a
     warning too many, and nothing is changed. */
  function verify() {
    clearTimeout(timer);
    timer = setTimeout(function () {
      if (inspect(readField()).token !== written) { lose(); }
    }, CHECK_AFTER);
  }

  function unwatch() {
    clearInterval(watching);
    watching = 0;
  }

  /* The state is no longer in the field: nothing on the page may go on saying that it is entered. The note is forgotten
     as shown, so that the next hand-in brings it again. */
  function lose() {
    unsaved = null;
    uncover();
    unwatch();
    if (said) {
      delete shown[said.textContent];
      said.remove();
      said = null;
    }
    warn();
  }

  /* Whoever empties or changes the field later must not read on that the state is entered. */
  function watch() {
    if (!said || watching) { return; }
    watching = setInterval(function () {
      if (readField().indexOf(written) < 0) { lose(); }
    }, 1000);
  }

  /* The frames of this description that may talk to this block: the same strict sandbox that moocp demands, never
     one inside a submission or a form. */
  function frames() {
    return Array.from(box.querySelectorAll('iframe[sandbox]')).filter(function (f) {
      return f.sandbox.length === 1 && f.sandbox.contains('allow-scripts') && !f.closest(TABLE + ', form');
    });
  }

  /* Each text once, in front of [before], else above the element, also while it has not registered yet. */
  function show(kind, text, before) {
    if (shown[text]) { return shown[text]; }
    var note = document.createElement('div'), at = before || frame || frames()[0] || place;
    note.className = 'alert ' + kind;
    note.setAttribute('role', 'alert');
    note.textContent = text;
    at.parentNode.insertBefore(note, at);
    shown[text] = note;
    return note;
  }

  function warn(text) {
    show('alert-warning', text || 'Das Abgeben aus dem Element funktioniert hier nicht. Bitte den Stand im Element ' +
      'als Datei speichern oder kopieren und von Hand über Moodles Abgabeformular abgeben.');
  }

  /* Scrolls to the button and keeps it in view while the editor and the element still change the height of the page;
     the first move of the person ends that. */
  function reveal(button) {
    function to() { button.scrollIntoView({ block: 'center' }); }
    /* Only one at a time: each further state would otherwise add its own. */
    if (endReveal) { endReveal(); }
    to();
    if (!window.ResizeObserver) { return; }
    var observer = new ResizeObserver(to), end = setTimeout(stop, CHECK_AFTER);
    function stop() {
      clearTimeout(end);
      observer.disconnect();
      MOVES.forEach(function (name) { window.removeEventListener(name, stop); });
      endReveal = null;
    }
    endReveal = stop;
    observer.observe(document.body);
    MOVES.forEach(function (name) { window.addEventListener(name, stop); });
  }

  function labelOf(button) { return (button.value || button.textContent).trim(); }

  function uncover() {
    if (!hint) { return; }
    hint.stop();
    hint.anchor.remove();
    hint = null;
  }

  function append(parent, tag, classes, css, text) {
    var made = document.createElement(tag);
    made.className = classes;
    made.style.cssText = css;
    made.textContent = text;
    parent.appendChild(made);
    return made;
  }

  function offer(parent, classes, text, act) {
    var made = append(parent, 'button', classes, '', text);
    made.type = 'button';
    made.addEventListener('click', act);
  }

  /* Lies over the element for whoever scrolls back up to it: entered is not saved. It is part of the page, next to the
     frame and never in it. The frame is neither moved nor wrapped, which would load it anew: a box of its own behind it
     carries the hint, so that both move together when something above them changes. The colours are the theme's; the
     system colours behind them only keep the text readable where the theme has none. */
  function cover() {
    /* Before the element has registered, only a single frame says which one it is. */
    var all = frames(), under = frame || (all.length === 1 ? all[0] : null);
    uncover();
    if (!unsaved || !under) { return; }
    var due = unsaved, anchor = document.createElement('div');
    anchor.style.cssText = 'position:relative;height:0';
    var panel = append(anchor, 'div', 'moocp-submission-hint', 'position:absolute;z-index:10;box-sizing:border-box;' +
      'display:flex;flex-direction:column;overflow-wrap:anywhere;background-color:Canvas;color:CanvasText', '');
    panel.setAttribute('role', 'group');
    panel.setAttribute('aria-label', 'Noch nicht gespeichert');
    var inside = append(panel, 'div', 'alert alert-warning', 'flex:1;margin:0;display:flex;flex-direction:column;' +
      'align-items:center;justify-content:center;text-align:center', '');
    append(inside, 'strong', 'h4', '', 'Noch nicht gespeichert!');
    append(inside, 'p', 'mb-2', 'margin-top:0.5rem', 'Der Stand ist eingetragen, aber noch nicht gespeichert. Bitte ' +
      'weiter unten „' + labelOf(due.button) + '“ drücken.');
    var choices = append(inside, 'div', '', '', '');
    offer(choices, 'btn btn-primary m-1', 'Nach unten zum Speichern', function () {
      reveal(due.button);
      /* The keyboard goes along, in front of the button and never onto it: a key press must not save. */
      due.note.focus({ preventScroll: true });
    });
    offer(choices, 'btn btn-secondary m-1', 'Weiter bearbeiten', function () {
      unsaved = null;
      uncover();
      under.focus({ preventScroll: true });
    });
    under.parentNode.insertBefore(anchor, under.nextSibling);
    /* Only over a frame that can be seen. Where the hint needs more room than the frame has, what follows moves down,
       so that nothing is covered and the description gets no scrollbar of its own. */
    function lay() {
      var seen = under.clientWidth > 0 && under.clientHeight > 0, room = 0;
      panel.style.display = seen ? 'flex' : 'none';
      if (seen) {
        var at = under.getBoundingClientRect(), from = anchor.getBoundingClientRect();
        panel.style.left = (at.left - from.left) + 'px';
        panel.style.top = (at.top - from.top) + 'px';
        panel.style.width = at.width + 'px';
        panel.style.minHeight = at.height + 'px';
        room = Math.max(0, at.top + panel.getBoundingClientRect().height - from.top);
      }
      anchor.style.height = room + 'px';
    }
    var next = 0;
    function later() {
      cancelAnimationFrame(next);
      next = requestAnimationFrame(lay);
    }
    var observer = window.ResizeObserver ? new ResizeObserver(later) : null;
    if (observer) { observer.observe(under); observer.observe(anchor); }
    /* An image that arrives late can move the frame without changing any size the observer watches. */
    window.addEventListener('resize', later);
    document.addEventListener('load', later, true);
    lay();
    hint = {
      anchor: anchor,
      stop: function () {
        if (observer) { observer.disconnect(); }
        window.removeEventListener('resize', later);
        document.removeEventListener('load', later, true);
        cancelAnimationFrame(next);
      }
    };
  }

  /* Says where the state is saved, at that button and with its own label, and over the element; the block never
     presses it. */
  function entered() {
    var button = page.area.closest('form').querySelector(SAVE);
    if (!button) {
      said = show('alert-info', 'Der Stand des Elements steht im Abgabefeld, ist aber noch nicht gespeichert. ' +
        'Gespeichert und abgegeben wird mit den Knöpfen von Moodle.');
      watch();
      return;
    }
    var note = show('alert-info', 'Der Stand des Elements ist eingetragen, aber noch nicht gespeichert. Zum Speichern ' +
      'jetzt hier „' + labelOf(button) + '“ drücken.', button.closest('[data-groupname], .fitem') || button);
    note.tabIndex = -1;
    said = note;
    watch();
    reveal(button);
    unsaved = { button: button, note: note };
    cover();
  }

  /* The browser asks before the page is left while the element has changes that are not handed in. */
  function ask(event) {
    /* Only where the element was told it can hand in (answer). */
    if (!page || !page.known || !page.canSubmit || !navigator.userActivation) { return; }
    event.preventDefault();
    event.returnValue = '';
  }

  /* A listener of its own: Moodle's check for changed forms keeps working beside it. */
  function arm(value) {
    if (value) { window.addEventListener('beforeunload', ask); }
    else { window.removeEventListener('beforeunload', ask); }
  }

  /* What the element says. Not asked while the block itself leaves for the edit form: the state is on its way. */
  function setOpen(value) {
    open = value;
    arm(value && !navigating);
  }

  /* The state on its way to the form: kept in this tab only, for this activity and person. */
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
    navigating = true;
    arm(false);
    clearTimeout(leaving);
    location.assign(location.pathname + '?' + query.toString());
    /* If the page is still here after a while, the way was stopped, by the person or the browser. Then the block takes
       messages again. A page that merely loads slowly has passed the question about leaving already. */
    leaving = setTimeout(function () {
      navigating = false;
      arm(open);
    }, CHECK_AFTER);
  }

  /* Whether other content of the field may go. A refusal holds for this state; messages sent meanwhile are dropped. */
  function mayReplace(token) {
    asking = true;
    var yes = window.confirm('Im Abgabefeld steht schon etwas anderes. Durch den Stand des Elements ersetzen?');
    setTimeout(function () { asking = false; }, 500);
    if (!yes) {
      refused = token;
      show('alert-info', 'Das Abgabefeld wurde nicht verändert. Soll der Stand des Elements doch hinein: ' +
        'das Feld leeren und im Element noch einmal abgeben.');
    }
    return yes;
  }

  /* The edit form: brings the kept state into the field, before the editor starts. */
  function startEditPage() {
    /* As the server sent it, whatever the browser or this block puts there later. */
    page.saved = inspect(page.area.defaultValue).token;
    page.canSubmit = true;
    var entry = kept(), field = inspect(readField()), token = field.token;
    if (entry && entry.token === page.saved) { forget(); entry = null; }
    if (entry) {
      token = entry.token;
      if (field.token === token && !field.foreign) {
        written = token;
        verify();
        entered();
      }
      else if (field.empty || (!field.foreign && field.token === entry.before) || mayReplace(token)) {
        writeField(token);
        entered();
      }
    } else { page.damaged = field.damaged; }
    page.state = token === null ? null : decode(token);
  }

  /* The assignment page: shows what is saved and nothing else, so that it never differs from what Moodle hands in. */
  function startViewPage() {
    var saved = page.table ? tokenIn(page.table, TEXT + ' ') : { token: null, damaged: false };
    forget();
    page.saved = saved.token;
    page.canSubmit = page.table !== null && page.edit;
    page.damaged = saved.damaged;
    page.state = saved.token === null ? null : decode(saved.token);
    page.broken = page.edit ? !page.table : document.querySelector(BESIDE_EDIT) !== null;
  }

  function start() {
    try { look(); } catch (e) { page = { known: false, broken: true }; }
    ready = true;
    if (waiting) { answer(); }
  }

  /* Which page this is shows in the field, the table and the button, never in a text or a version. */
  function look() {
    var ids = window.M && window.M.cfg ? window.M.cfg : {}; /* Moodle: the page's own ids. */
    var query = new URLSearchParams(location.search), mark = document.querySelector(FORM);
    var area = document.querySelector(FIELD), form = area ? area.closest('form') : (mark ? mark.closest('form') : null);
    var editing = form !== null || query.get('action') === 'editsubmission';
    page = {
      cmid: ids.contextInstanceId, key: KEY + ids.contextInstanceId + '-' + ids.userId, state: null, saved: null,
      canSubmit: false, damaged: false, broken: false,
      area: area, table: document.querySelector(TABLE), edit: document.querySelector(EDIT) !== null
    };
    page.known = Boolean(area || page.table || page.edit);
    if (!ids.contextInstanceId || !ids.userId) { page.broken = page.known || editing; page.known = false; return; }
    /* Someone edits the submission of another person: not the business of the element. */
    var person = form ? form.querySelector(PERSON) : null, asked = query.get('userid');
    if ((asked && asked !== '0' && asked !== String(ids.userId)) || (person && person.value !== String(ids.userId))) {
      page.known = false;
      return;
    }
    forgetOthers(ids.userId);
    if (editing && (!area || !person)) { page.known = false; page.broken = true; }
    else if (area) { startEditPage(); }
    else if (page.known) { startViewPage(); }
  }

  function send(state, canSubmit) {
    /* The sandboxed frame has no origin that could be named here; the message goes to this one frame only. */
    frame.contentWindow.postMessage({ moocpSubmission: PROTOCOL, type: 'load', state: state, canSubmit: canSubmit }, '*');
  }

  function answer() {
    if (page.broken) { warn(); }
    if (page.damaged) {
      warn('Der gespeicherte Stand des Elements ist beschädigt und wurde nicht geladen. In der Abgabe wurde nichts verändert.');
    }
    if (!page.known) { return; }
    if (conflict) {
      warn('In der Beschreibung wollen mehrere Elemente abgeben. Aus keinem davon wird etwas eingetragen. ' +
        'Bitte den Stand von Hand über Moodles Abgabeformular abgeben.');
      send(null, false);
      return;
    }
    send(page.state, page.canSubmit && Boolean(navigator.userActivation));
  }

  function submit(state) {
    /* Only right after the learner has clicked or typed: a click in the frame counts for this page as well. */
    if (!navigator.userActivation || !navigator.userActivation.isActive) { return; }
    if (conflict || navigating || asking || !ready || !page.known || !page.canSubmit) { return; }
    var token = encode(state);
    if (token === null) { warn('Der Stand des Elements ist zu groß für das Abgabefeld. Es wurde nichts eingetragen.'); return; }
    if (!page.area) {
      if (keep(token, page.saved)) { openEditPage(); } else { warn(); }
      return;
    }
    var field = inspect(readField());
    /* A refusal holds as long as anything stands in the field, a valid state as well. */
    if ((refused === token && !field.empty) || (field.foreign && !mayReplace(token))) { return; }
    refused = null;
    keep(token, page.saved);
    writeField(token);
    setOpen(false);
    page.state = state;
    entered();
  }

  /* A second frame that registers ends the exchange: nothing says which of them the submission belongs to. */
  function register(source) {
    var found = frames().filter(function (f) { return f.contentWindow === source; })[0];
    if (!found) { return; }
    /* With two elements nothing is taken, so nothing can be open either. */
    if (frame && found !== frame) {
      conflict = true;
      unsaved = null;
      uncover();
      setOpen(false);
    }
    frame = frame || found;
    if (unsaved && !hint) { cover(); }
    if (ready) { answer(); } else { waiting = true; }
  }

  window.addEventListener('message', function (event) {
    var data = event.data;
    if (!data || typeof data !== 'object' || data.moocpSubmission !== PROTOCOL) { return; }
    if (data.type === 'register') { register(event.source); }
    else if (data.type === 'submit' && frame && frame.contentWindow === event.source) {
      if (typeof data.state === 'string' && data.state !== '') { submit(data.state); }
    } else if (data.type === 'changes' && frame && frame.contentWindow === event.source) {
      if (typeof data.open === 'boolean' && !conflict) { setOpen(data.open); }
    }
  });

  window.addEventListener('pagehide', unwatch);

  /* Back from the edit form to a page the browser had set aside: as if it was loaded anew. */
  window.addEventListener('pageshow', function (event) {
    if (!event.persisted) { return; }
    navigating = false;
    clearTimeout(leaving);
    /* A page brought back after saving would still say that nothing is saved. */
    unsaved = null;
    uncover();
    watch();
    if (ready && page.known && !page.area) { forget(); }
  });

  if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', start); } else { start(); }
})();
/* moocp:abgabebaustein:ende */''';
