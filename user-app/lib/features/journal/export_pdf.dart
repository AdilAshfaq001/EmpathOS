import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../data/journal_files.dart';
import '../../data/models.dart';
import 'rich/rich_doc.dart';

/// Export (Journal spec): one folder per export, one PDF per entry named after
/// its title. An entry with no title is named by its date and time; two entries
/// with the same title get their date and time added.

String exportFolderName(DateTime now) => 'EmpathOS Journal ${DateFormat('yyyy-MM-dd').format(now)}';

/// File names for [entries], in the same order.
List<String> exportFileNames(List<JournalEntry> entries) {
  String stamp(JournalEntry e) => DateFormat('yyyy-MM-dd HH-mm').format(e.createdAt);
  String clean(String s) => s
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^\.+'), '');
  final titles = [for (final e in entries) clean(e.title)];
  final counts = <String, int>{};
  for (final t in titles) {
    if (t.isNotEmpty) counts[t.toLowerCase()] = (counts[t.toLowerCase()] ?? 0) + 1;
  }
  final used = <String>{};
  final out = <String>[];
  for (var i = 0; i < entries.length; i++) {
    final t = titles[i];
    var base = t.isEmpty ? stamp(entries[i]) : (counts[t.toLowerCase()]! > 1 ? '$t ${stamp(entries[i])}' : t);
    if (base.length > 100) base = base.substring(0, 100).trim();
    var name = '$base.pdf';
    for (var n = 2; !used.add(name.toLowerCase()); n++) {
      name = '$base ($n).pdf';
    }
    out.add(name);
  }
  return out;
}

/// The fonts embedded in exported PDFs (Nunito, as in the app).
class PdfFonts {
  const PdfFonts(this.regular, this.bold, this.italic, this.boldItalic, this.extraBold);

  final ByteData regular;
  final ByteData bold;
  final ByteData italic;
  final ByteData boldItalic;
  final ByteData extraBold;

  static Future<PdfFonts> load() async => PdfFonts(
    await rootBundle.load('assets/fonts/Nunito-Regular.ttf'),
    await rootBundle.load('assets/fonts/Nunito-Bold.ttf'),
    await rootBundle.load('assets/fonts/Nunito-Italic.ttf'),
    await rootBundle.load('assets/fonts/Nunito-BoldItalic.ttf'),
    await rootBundle.load('assets/fonts/Nunito-ExtraBold.ttf'),
  );
}

/// An entry with its photos, ready to print.
class ExportItem {
  const ExportItem(this.entry, this.photos);

  final JournalEntry entry;
  final List<Uint8List> photos;
}

/// Builds the PDFs off the main thread.
Future<List<ExportFile>> buildExportFiles(List<ExportItem> items, PdfFonts fonts) {
  final names = exportFileNames([for (final i in items) i.entry]);
  return Isolate.run(() async {
    final out = <ExportFile>[];
    for (var i = 0; i < items.length; i++) {
      out.add(ExportFile(names[i], await entryPdf(items[i], fonts)));
    }
    return out;
  });
}

const _ink = PdfColor.fromInt(0xFF1F2A33);
const _muted = PdfColor.fromInt(0xFF6B7782);
const _prompt = PdfColor.fromInt(0xFF8A4F16);

Future<Uint8List> entryPdf(ExportItem item, PdfFonts fonts) async {
  final e = item.entry;
  final theme = pw.ThemeData.withFont(
    base: pw.Font.ttf(fonts.regular),
    bold: pw.Font.ttf(fonts.bold),
    italic: pw.Font.ttf(fonts.italic),
    boldItalic: pw.Font.ttf(fonts.boldItalic),
  );
  final extraBold = pw.Font.ttf(fonts.extraBold);
  final doc = pw.Document(title: e.displayTitle, author: 'EmpathOS Journal', creator: 'EmpathOS');
  final when = '${DateFormat('EEEE, d MMMM y').format(e.createdAt)} · ${DateFormat('h:mm a').format(e.createdAt)}';
  const body = pw.TextStyle(fontSize: 12, lineSpacing: 3, color: _ink);

  pw.TextSpan runSpan(Run r) {
    final s = r.style;
    final decorations = [if (s.underline) pw.TextDecoration.underline, if (s.strike) pw.TextDecoration.lineThrough];
    return pw.TextSpan(
      text: r.text,
      style: pw.TextStyle(
        fontWeight: s.bold || s.prompt ? pw.FontWeight.bold : null,
        fontStyle: s.italic ? pw.FontStyle.italic : null,
        color: s.prompt ? _prompt : (s.colour != 0 ? PdfColor.fromInt(fontColours[s.colour]) : null),
        decoration: decorations.isEmpty ? null : pw.TextDecoration.combine(decorations),
      ),
    );
  }

  final blocks = <pw.Widget>[];
  var n = 0;
  for (final b in e.doc.trimmed().blocks) {
    n = b.kind == BlockKind.numbered ? n + 1 : 0;
    final text = pw.RichText(
      text: pw.TextSpan(style: body, children: [for (final r in b.runs) runSpan(r)]),
    );
    if (b.kind == BlockKind.paragraph) {
      blocks.add(
        pw.Padding(padding: const pw.EdgeInsets.only(bottom: 4), child: b.runs.isEmpty ? pw.SizedBox(height: 8) : text),
      );
    } else {
      final marker = switch (b.kind) {
        BlockKind.bullet => '•',
        BlockKind.dash => '–',
        _ => '$n.',
      };
      blocks.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 3, left: 6),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(width: 18, child: pw.Text(marker, style: body)),
              pw.Expanded(child: text),
            ],
          ),
        ),
      );
    }
  }

  doc.addPage(
    pw.MultiPage(
      theme: theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(56, 56, 56, 56),
      build: (_) => [
        pw.Text(
          when,
          style: pw.TextStyle(fontSize: 10, color: _muted, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        if (e.title.isNotEmpty) ...[
          pw.Text(
            e.title,
            style: pw.TextStyle(font: extraBold, fontSize: 22, color: _ink),
          ),
          pw.SizedBox(height: 12),
        ] else
          pw.SizedBox(height: 4),
        ...blocks,
        for (final p in item.photos) ...[
          pw.SizedBox(height: 14),
          pw.ClipRRect(
            horizontalRadius: 8,
            verticalRadius: 8,
            child: pw.Image(pw.MemoryImage(p), fit: pw.BoxFit.contain, height: 320),
          ),
        ],
      ],
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          ctx.pagesCount > 1 ? 'EmpathOS Journal · ${ctx.pageNumber} of ${ctx.pagesCount}' : 'EmpathOS Journal',
          style: const pw.TextStyle(fontSize: 8, color: _muted),
        ),
      ),
    ),
  );
  return doc.save();
}
