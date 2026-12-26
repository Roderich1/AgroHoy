/// A cell in a captured report. Exporters render these values without deriving
/// balances, margins, taxes, or allocations a second time.
sealed class IntegralReportCell {
  const IntegralReportCell();
}

final class IntegralReportText extends IntegralReportCell {
  const IntegralReportText(this.value);

  final String value;
}

final class IntegralReportMoney extends IntegralReportCell {
  const IntegralReportMoney(this.cents);

  /// A null amount is not recorded; zero is a recorded amount.
  final int? cents;
}

final class IntegralReportSection {
  IntegralReportSection({
    required this.title,
    required List<String> headers,
    required List<List<IntegralReportCell>> rows,
  }) : headers = List.unmodifiable(headers),
       rows = List.unmodifiable(rows.map(List<IntegralReportCell>.unmodifiable)) {
    if (title.trim().isEmpty ||
        this.headers.isEmpty ||
        this.headers.length > 8 ||
        this.headers.any((header) => header.trim().isEmpty)) {
      throw ArgumentError('A report section needs a title and 1–8 column headers.');
    }
    if (this.rows.any((row) => row.length != this.headers.length)) {
      throw ArgumentError('Each report row must match its section headers.');
    }
  }

  final String title;
  final List<String> headers;
  final List<List<IntegralReportCell>> rows;
}

/// An immutable campaign report captured by the application before export.
final class IntegralReportData {
  IntegralReportData({
    required this.title,
    required this.campaignName,
    this.subject,
    required this.fileStem,
    required List<IntegralReportSection> sections,
  }) : sections = List.unmodifiable(sections) {
    if (title.trim().isEmpty ||
        campaignName.trim().isEmpty ||
        this.sections.isEmpty) {
      throw ArgumentError('A report needs a title, campaign, and sections.');
    }
  }

  final String title;
  final String campaignName;
  final String? subject;
  final String fileStem;
  final List<IntegralReportSection> sections;
}
