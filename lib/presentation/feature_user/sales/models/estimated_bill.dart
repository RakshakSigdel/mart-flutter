/// A printable quotation, kept separate from sale and inventory records.
class EstimatedBillLine {
  const EstimatedBillLine({
    required this.particulars,
    required this.quantity,
    required this.rate,
  });

  final String particulars;
  final double quantity;
  final double rate;

  double get amount => (quantity * rate * 100).roundToDouble() / 100;
}

class EstimatedBill {
  EstimatedBill({
    required this.companyName,
    required this.partyName,
    required this.date,
    required List<EstimatedBillLine> lines,
  }) : lines = List.unmodifiable(lines);

  final String companyName;
  final String partyName;

  /// Bikram Sambat date displayed on the estimate.
  final String date;
  final List<EstimatedBillLine> lines;

  double get total => lines.fold(0, (sum, line) => sum + line.amount);
}
