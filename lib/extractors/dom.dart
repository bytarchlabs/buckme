// DOM helpers for the native extractors, layered on package:html.
//
// The regex helpers in html.dart stay for small snippets and odd markup; these
// helpers cover pages that need real selectors, nested markup or attributes.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

import 'html.dart';

/// Parses [source] into an HTML document.
dom.Document parseHtml(String source) => parser.parse(source);

/// The first descendant of [root] matching [selector], or null.
dom.Element? selectFirst(dom.Node root, String selector) {
  if (root is dom.Document) return root.querySelector(selector);
  if (root is dom.Element) return root.querySelector(selector);
  return null;
}

/// Every descendant of [root] matching [selector].
List<dom.Element> selectAll(dom.Node root, String selector) {
  if (root is dom.Document) return root.querySelectorAll(selector);
  if (root is dom.Element) return root.querySelectorAll(selector);
  return const [];
}

/// The value of attribute [name] on [element], case-insensitive, or null.
String? attrOfNode(dom.Element? element, String name) {
  if (element == null) return null;
  final direct = element.attributes[name];
  if (direct != null) return direct;
  final lower = name.toLowerCase();
  for (final entry in element.attributes.entries) {
    if (entry.key.toString().toLowerCase() == lower) return entry.value;
  }
  return null;
}

/// The trimmed text of [element] ('' when null).
String textOf(dom.Element? element) => element?.text.trim() ?? '';

/// The trimmed direct text children of [element], without nested elements.
String ownTextOf(dom.Element? element) {
  if (element == null) return '';
  return element.nodes
      .whereType<dom.Text>()
      .map((t) => t.data)
      .join()
      .trim();
}

/// The inner HTML of [element] ('' when null).
String htmlOf(dom.Element? element) => element?.innerHtml ?? '';

/// The raw text of every <script> under [root], in document order.
List<String> scriptTexts(dom.Node root) =>
    [for (final script in selectAll(root, 'script')) script.text];

/// The text of the first <title> under [root] ('' when missing).
String titleOfDom(dom.Node root) => textOf(selectFirst(root, 'title'));

/// The content attribute of the first meta tag with [property] under [root].
String? metaContentOf(dom.Node root, String property) {
  for (final meta in selectAll(root, 'meta')) {
    final prop = attrOfNode(meta, 'property') ?? attrOfNode(meta, 'name');
    if (prop == property) return attrOfNode(meta, 'content');
  }
  return null;
}

/// The fields of the first form (or of the document when there is no form):
/// text/hidden/checked inputs plus selected select options.
Map<String, String> formFields(String html, {String selector = 'form'}) {
  final doc = parseHtml(html);
  final form = selectFirst(doc, selector) ?? doc.documentElement;
  if (form == null) return {};
  final fields = <String, String>{};
  for (final input in selectAll(form, 'input')) {
    final name = attrOfNode(input, 'name');
    if (name == null || name.isEmpty) continue;
    final type = (attrOfNode(input, 'type') ?? '').toLowerCase();
    if (type == 'submit' ||
        type == 'button' ||
        type == 'image' ||
        type == 'reset' ||
        type == 'file') {
      continue;
    }
    if ((type == 'checkbox' || type == 'radio') &&
        attrOfNode(input, 'checked') == null) {
      continue;
    }
    fields[name] = attrOfNode(input, 'value') ?? '';
  }
  for (final select in selectAll(form, 'select')) {
    final name = attrOfNode(select, 'name');
    if (name == null || name.isEmpty) continue;
    final options = selectAll(select, 'option');
    if (options.isEmpty) continue;
    final chosen = options.firstWhere(
      (o) => attrOfNode(o, 'selected') != null,
      orElse: () => options.first,
    );
    fields[name] = attrOfNode(chosen, 'value') ?? textOf(chosen);
  }
  return fields;
}

/// Encodes [fields] as an application/x-www-form-urlencoded query string.
String formQuery(Map<String, String> fields) => fields.entries
    .map((e) =>
        '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
    .join('&');

/// The form fields of [html] as a query string, or null when there are none
/// (the helper behind CloudStream's getPostForm).
String? getPostForm(String html, {String selector = 'form'}) {
  final fields = formFields(html, selector: selector);
  if (fields.isEmpty) return null;
  return formQuery(fields);
}

/// Frame URLs embedded in a page (iframe/embed/frame src or data-src),
/// resolved against [base], deduplicated.
List<String> embeddedUrls(String html, String base) {
  final doc = parseHtml(html);
  final urls = <String>[];
  for (final el in selectAll(doc, 'iframe, embed, frame')) {
    final raw = attrOfNode(el, 'src') ?? attrOfNode(el, 'data-src');
    if (raw == null || raw.trim().isEmpty) continue;
    final url = fixUrl(raw, base);
    if (url.startsWith('http') && !urls.contains(url)) urls.add(url);
  }
  return urls;
}
