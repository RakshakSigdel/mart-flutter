import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nepali_date_picker/nepali_date_picker.dart' as nepali;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../../../core/core.dart';
import '../../../feature_shared/auth/controller/auth_controller.dart';
import '../../returns/widgets/nepali_date_input.dart';
import '../models/estimated_bill.dart';
import '../services/estimated_bill_pdf.dart';

class EstimatedBillScreen extends ConsumerStatefulWidget {
  const EstimatedBillScreen({super.key});

  @override
  ConsumerState<EstimatedBillScreen> createState() =>
      _EstimatedBillScreenState();
}

class _EstimatedBillScreenState extends ConsumerState<EstimatedBillScreen> {
  final _form = GlobalKey<FormState>();
  final _company = TextEditingController();
  final _party = TextEditingController();
  final _rows = List.generate(10, (_) => _EstimateRow());
  var _date = nepali.NepaliDateTime.now();
  bool _printing = false;
  bool _saving = false;

  bool get _exporting => _printing || _saving;

  @override
  void initState() {
    super.initState();
    final auth = ref.read(authControllerProvider);
    if (auth is AuthAuthenticated)
      _company.text = auth.session.companyName ?? '';
  }

  @override
  void dispose() {
    _company.dispose();
    _party.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  double get _total => _rows.fold(0, (sum, row) => sum + row.amount);

  Future<void> _pickDate() async {
    final date = await nepali.showNepaliDatePicker(
      context: context,
      initialDate: _date,
      firstDate: firstReturnNepaliDate,
      lastDate: lastReturnNepaliDate,
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  void _removeRow(_EstimateRow row) {
    setState(() => _rows.remove(row));
    WidgetsBinding.instance.addPostFrameCallback((_) => row.dispose());
  }

  Future<void> _export({required bool savePdf}) async {
    if (_exporting || !_form.currentState!.validate()) return;
    final filled = _rows.where((row) => row.isFilled).toList();
    if (filled.isEmpty) {
      AppSnackBar.error(
        context,
        'Enter at least one item to export an estimate.',
      );
      return;
    }
    // Snapshot the form so every print-layout callback uses the same estimate.
    final bill = EstimatedBill(
      companyName: _company.text.trim(),
      partyName: _party.text.trim(),
      date: formatReturnNepaliDate(_date),
      lines: [for (final row in filled) row.toLine()],
    );
    setState(() {
      _saving = savePdf;
      _printing = !savePdf;
    });
    try {
      final bytes = await buildEstimatedBillPdf(bill);
      if (!mounted) return;
      final filename = 'estimated-bill-${bill.date}.pdf';
      if (savePdf) {
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Save estimated bill as PDF',
          fileName: filename,
          type: FileType.custom,
          allowedExtensions: ['pdf'],
          bytes: bytes,
        );
        if (mounted && path != null) {
          AppSnackBar.success(context, 'Estimated bill saved as PDF.');
        }
      } else {
        await Printing.layoutPdf(
          name: filename,
          format: PdfPageFormat.a4,
          dynamicLayout: false,
          onLayout: (_) async => bytes,
        );
      }
    } catch (error) {
      if (mounted)
        AppSnackBar.error(
          context,
          'Could not ${savePdf ? 'save' : 'print'} estimated bill: $error',
        );
    } finally {
      if (mounted) {
        setState(() {
          _printing = false;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(title: const Text('Create estimated bill')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: AbsorbPointer(
              absorbing: _exporting,
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      color: Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'ESTIMATED',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 20),
                            TextFormField(
                              controller: _company,
                              maxLength: 100,
                              decoration: const InputDecoration(
                                labelText: 'Company Name',
                                counterText: '',
                              ),
                              validator: (value) =>
                                  value == null || value.trim().isEmpty
                                  ? 'Enter a company name'
                                  : null,
                            ),
                            const SizedBox(height: 20),
                            Wrap(
                              spacing: 24,
                              runSpacing: 16,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SizedBox(
                                  width: 350,
                                  child: TextFormField(
                                    controller: _party,
                                    maxLength: 100,
                                    decoration: const InputDecoration(
                                      labelText: 'Party Name',
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _pickDate,
                                  icon: const Icon(
                                    Icons.calendar_today_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    'Date (BS): ${formatReturnNepaliDate(_date)}',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                return SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: SizedBox(
                                    width: math.max(760, constraints.maxWidth),
                                    child: _table(),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 16),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () =>
                                    setState(() => _rows.add(_EstimateRow())),
                                icon: const Icon(Icons.add),
                                label: const Text('Add row'),
                              ),
                            ),
                            const Divider(height: 32),
                            Text(
                              'Total Amount: NPR ${_total.toStringAsFixed(2)}',
                              key: const ValueKey('estimate-total'),
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Fill in particulars, quantity and rate. Amounts are calculated automatically. '
                      'Estimates are not saved as sales and do not change stock.',
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        AppButton(
                          label: 'Save as PDF',
                          leading: const Icon(Icons.download_outlined),
                          variant: AppButtonVariant.secondary,
                          isLoading: _saving,
                          onPressed: _exporting
                              ? null
                              : () => _export(savePdf: true),
                        ),
                        AppButton(
                          label: 'Print estimated bill',
                          leading: const Icon(Icons.print_outlined),
                          isLoading: _printing,
                          onPressed: _exporting
                              ? null
                              : () => _export(savePdf: false),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _table() {
    return Table(
      border: TableBorder.all(color: Colors.grey.shade400),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {
        0: FixedColumnWidth(52),
        1: FlexColumnWidth(4),
        2: FlexColumnWidth(1.3),
        3: FlexColumnWidth(1.3),
        4: FlexColumnWidth(1.5),
        5: FixedColumnWidth(44),
      },
      children: [
        TableRow(
          decoration: BoxDecoration(color: Colors.grey.shade100),
          children: [
            for (final title in [
              'Sl No.',
              'Particulars',
              'Quantity',
              'Rate',
              'Amount',
              '',
            ])
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 16,
                ),
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
          ],
        ),
        for (var index = 0; index < _rows.length; index++)
          TableRow(
            key: ObjectKey(_rows[index]),
            children: [
              Text('${index + 1}', textAlign: TextAlign.center),
              _field(
                _rows[index],
                index,
                'particulars',
                _rows[index].particulars,
              ),
              _field(_rows[index], index, 'quantity', _rows[index].quantity),
              _field(_rows[index], index, 'rate', _rows[index].rate),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _rows[index].isFilled
                      ? _rows[index].amount.toStringAsFixed(2)
                      : '',
                  textAlign: TextAlign.right,
                ),
              ),
              IconButton(
                tooltip: 'Remove row ${index + 1}',
                onPressed: () => _removeRow(_rows[index]),
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
      ],
    );
  }

  Widget _field(
    _EstimateRow row,
    int index,
    String name,
    TextEditingController controller,
  ) {
    final numeric = name != 'particulars';
    return Semantics(
      label: 'Row ${index + 1} $name',
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: TextFormField(
          key: ValueKey('estimate-$name-$index'),
          controller: controller,
          maxLength: numeric ? 16 : 160,
          keyboardType: numeric
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          textAlign: numeric ? TextAlign.right : TextAlign.left,
          decoration: InputDecoration(
            isDense: true,
            counterText: '',
            hintText: index == 0 ? (numeric ? '0' : 'Item description') : null,
            errorMaxLines: 3,
          ),
          onChanged: (_) => setState(() {}),
          validator: (value) {
            if (!row.isFilled) return null;
            final text = value?.trim() ?? '';
            if (!numeric) return text.isEmpty ? 'Enter particulars' : null;
            final number = double.tryParse(text);
            if (number == null ||
                !number.isFinite ||
                number < 0 ||
                number > 999999999 ||
                (name == 'quantity' && number == 0)) {
              return name == 'quantity'
                  ? 'Enter a positive quantity'
                  : 'Enter a valid rate (0 or more)';
            }
            final precision = name == 'rate' ? 2 : 3;
            if (!RegExp('^\\d+(\\.\\d{1,$precision})?\$').hasMatch(text)) {
              return 'Use up to $precision decimal places';
            }
            return null;
          },
        ),
      ),
    );
  }
}

class _EstimateRow {
  final particulars = TextEditingController();
  final quantity = TextEditingController();
  final rate = TextEditingController();

  bool get isFilled => [
    particulars,
    quantity,
    rate,
  ].any((field) => field.text.trim().isNotEmpty);

  double get amount {
    final q = double.tryParse(quantity.text) ?? 0;
    final r = double.tryParse(rate.text) ?? 0;
    if (!q.isFinite ||
        !r.isFinite ||
        q < 0 ||
        r < 0 ||
        q > 999999999 ||
        r > 999999999) {
      return 0;
    }
    return (q * r * 100).roundToDouble() / 100;
  }

  EstimatedBillLine toLine() => EstimatedBillLine(
    particulars: particulars.text.trim(),
    quantity: double.parse(quantity.text.trim()),
    rate: double.parse(rate.text.trim()),
  );

  void dispose() {
    particulars.dispose();
    quantity.dispose();
    rate.dispose();
  }
}
