// DOM helpers for the native extractors, layered on package:html.
//
// The regex helpers in html.dart stay for small snippets and odd markup; these
// helpers cover pages that need real selectors, nested markup or attributes.

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as parser;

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
