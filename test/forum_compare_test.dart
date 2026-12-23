import 'package:flutter_test/flutter_test.dart';
import 'package:moocp/moodle/forum_compare.dart';

List<String>? _diff(String sent, String stored, {String subject = 'ZZ Bericht', String? storedSubject}) =>
    forumDifferences(sentSubject: subject, sentHtml: sent, subject: storedSubject ?? subject, html: stored);

void main() {
  test('what Moodle changes while displaying a post is no difference', () {
    // Shapes as measured on Moodle 5.1 (filters on, teacher content not trusted).
    const sent = '<!-- Kommentar -->\n<h3 id="bericht">Bericht</h3>\n'
        '<p>Ein <a href="#bericht">Sprung</a>, ein <a href="https://moodle.schule.example/x" target="_blank">Ziel</a> '
        'und https://moodle.schule.example/y sowie Ankündigungen, www.example.org. ä &amp; &nbsp;x \\(a^2\\)</p>\n'
        '<p style="border-width:2px; border-style: solid">Rand<br/></p>\n'
        '<pre>  a\n    b</pre>\n';
    const stored = '<span class="filter_mathjaxloader_equation">\n<h3 id="bericht">Bericht</h3>\n'
        '<p>Ein <a href="#bericht">Sprung</a>, ein <a href="https://moodle.schule.example/x" target="_blank" '
        'rel="noreferrer noopener">Ziel</a> und <a href="https://moodle.schule.example/y" class="_blanktarget">'
        'https://moodle.schule.example/y</a> sowie <a class="autolink" title="Ankündigungen" '
        'href="https://moodle.schule.example/mod/forum/view.php?id=7">Ankündigungen</a>, '
        '<a href="http://www.example.org" class="_blanktarget">www.example.org</a>. ä &amp; &nbsp;x '
        '<span class="nolink">\\(a^2\\)</span></p>\n'
        '<p style="border-width:2px;border-style:solid;">Rand<br></p>\n'
        '<pre>  a\n    b</pre>\n</span>';
    expect(_diff(sent, stored), isEmpty);
  });

  test('a removed script is a difference and nothing from the post is quoted', () {
    expect(_diff('<p>a</p><script>var zz;</script>', '<p>a</p>'), contains('Elemente entfernt: script'));
  });

  test('a lost id is a lost jump mark', () {
    expect(_diff('<h3 id="bericht">B</h3>', '<h3>B</h3>'), ['Sprungmarken (id oder name) verloren']);
  });

  test('removed attributes and elements are named', () {
    final result = _diff(
      '<p data-zz="1" role="alert">a</p><details><summary>b</summary></details>',
      '<p>a</p>b',
    );
    expect(result, containsAll(['Elemente entfernt: details, summary', 'Attribute entfernt oder geändert: data-zz, role']));
  });

  test('changed text, subject and additions are reported without quoting Moodle', () {
    final result = _diff('<p>alt</p>', '<p>neu GEHEIM</p><img src="x">', storedSubject: 'GEHEIM');
    expect(result, containsAll(['Betreff', 'Text', 'Moodle hat Elemente hinzugefügt']));
    expect(result?.join(), isNot(contains('GEHEIM')));
  });

  test('an author link keeps its difference even inside the filter wrappers', () {
    expect(
      _diff('<a href="#a">x</a>', '<span class="filter_mathjaxloader_equation"><a href="#b">x</a></span>'),
      ['Attribute entfernt oder geändert: href'],
    );
  });

  const smiley = '<img class="icon emoticon" alt="lächelnd" title="lächelnd" src="https://moodle.schule.example/s/smiley">';

  test('a text smiley shown as an image gives no verdict', () {
    expect(_diff('<p>gut :-)</p>', '<p>gut $smiley</p>'), isNull);
  });

  test('a certain difference beside a smiley is still reported', () {
    expect(
      _diff('<h3 id="a">A</h3><p data-zz="1">gut :-)</p>', '<h3>A</h3><p>gut $smiley</p>', storedSubject: 'ZZ'),
      ['Betreff', 'Sprungmarken (id oder name) verloren', 'Attribute entfernt oder geändert: data-zz'],
    );
  });

  test('a smiley image that was sent is compared like any element', () {
    expect(_diff('<p>a $smiley</p>', '<p>a $smiley</p>'), isEmpty);
    expect(_diff('<p>a $smiley</p>', '<p>b $smiley</p>'), ['Text']);
  });

  test('an HTML-escaped subject from the service is the same subject', () {
    expect(_diff('<p>a</p>', '<p>a</p>', subject: 'A & "B" \'C\'', storedSubject: 'A &amp; &quot;B&quot; &#039;C&#039;'), isEmpty);
    // Entities are resolved once, tags are not stripped.
    expect(_diff('<p>a</p>', '<p>a</p>', subject: '<b>A</b>', storedSubject: 'A'), ['Betreff']);
    expect(_diff('<p>a</p>', '<p>a</p>', subject: 'A &lt; B', storedSubject: 'A &amp;lt; B'), ['Betreff']);
  });
}
