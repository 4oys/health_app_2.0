import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/theme.dart';
import '../../health/domain/models.dart';
import '../data/food_catalog.dart';
import 'nutrient_badges.dart';

Future<bool> showProductPicker(
  BuildContext context, {
  required String meal,
  required DateTime date,
  required List<Product> catalog,
  List<FoodEntry> history = const [],
  required Future<bool> Function(List<FoodEntry>) onSave,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: context.colors.background,
      builder: (_) => _ProductPicker(
        meal: meal,
        date: date,
        catalog: catalog,
        recent: _recentProducts(history),
        onSave: onSave,
      ),
    ) ??
    false;

Object _productKey(Product product) => product.barcode.isNotEmpty
    ? product.barcode
    : (
        product.name.trim().toLowerCase(),
        product.kcal,
        product.protein,
        product.fat,
        product.carbs,
      );

List<Product> _recentProducts(List<FoodEntry> history) {
  final seen = <Object>{};
  return [
    for (final entry in history.reversed)
      if (seen.add(_productKey(entry.product))) entry.product,
  ].take(10).toList();
}

class _ProductPicker extends StatefulWidget {
  const _ProductPicker({
    required this.meal,
    required this.date,
    required this.catalog,
    required this.recent,
    required this.onSave,
  });
  final String meal;
  final DateTime date;
  final List<Product> catalog;
  final List<Product> recent;
  final Future<bool> Function(List<FoodEntry>) onSave;

  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  static const _labelInset = 12.0;

  final search = TextEditingController();
  final grams = TextEditingController(text: '100');
  final api = FoodCatalog();
  final draft = <FoodEntry>[];
  Timer? debounce;
  int request = 0;
  bool loading = false;
  bool searchFailed = false;
  bool saving = false;
  String? message;
  List<Product> remote = [];
  Product? selected;

  @override
  void dispose() {
    debounce?.cancel();
    api.close();
    search.dispose();
    grams.dispose();
    super.dispose();
  }

  void searchChanged(String value) {
    debounce?.cancel();
    final current = ++request;
    final query = value.trim();
    setState(() {
      selected = null;
      remote = [];
      message = null;
      searchFailed = false;
      loading = query.length >= 2;
    });
    if (query.length < 2) return;
    debounce = Timer(const Duration(milliseconds: 650), () async {
      try {
        final results = await api.search(query);
        if (!mounted || current != request) return;
        setState(() {
          remote = results;
          loading = false;
        });
      } catch (_) {
        if (!mounted || current != request) return;
        setState(() {
          loading = false;
          searchFailed = true;
        });
      }
    });
  }

  void select(Product product) {
    debounce?.cancel();
    request++;
    FocusScope.of(context).unfocus();
    setState(() {
      selected = product;
      searchFailed = false;
      loading = false;
      message = null;
      grams.text = '100';
    });
  }

  Future<void> createProduct() async {
    FocusScope.of(context).unfocus();
    final product = await showDialog<Product>(
      context: context,
      builder: (_) => const _ManualProductDialog(),
    );
    if (mounted && product != null) select(product);
  }

  Future<void> lookup(String code) async {
    if (!RegExp(r'^\d{8,14}$').hasMatch(code)) {
      setState(() => message = 'Введите штрихкод из 8–14 цифр.');
      return;
    }
    debounce?.cancel();
    final current = ++request;
    setState(() {
      selected = null;
      searchFailed = false;
      loading = true;
      remote = [];
      message = null;
    });
    try {
      final result = await api.barcode(code);
      if (!mounted || current != request) return;
      if (result != null) {
        select(result);
      } else {
        setState(() {
          loading = false;
          message = 'По этому штрихкоду нет карточки с полными КБЖУ.';
        });
      }
    } catch (_) {
      if (!mounted || current != request) return;
      setState(() {
        loading = false;
        message = 'Не удалось проверить штрихкод. Попробуйте ещё раз.';
      });
    }
  }

  Future<void> scan() async {
    final code = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _BarcodeScanner()));
    if (mounted && code != null) await lookup(code);
  }

  void addToDraft() {
    final product = selected;
    final amount = parsePortionGrams(grams.text);
    if (product == null || amount == null) {
      setState(
        () => message = 'Введите вес от 0 до 100 000 г, не включая ноль.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      draft.add(
        FoodEntry(
          id: DateTime.now().microsecondsSinceEpoch,
          product: product,
          meal: widget.meal,
          grams: amount,
          date: widget.date,
        ),
      );
      selected = null;
      search.clear();
      remote = [];
      message = null;
    });
  }

  Future<void> save() async {
    if (saving || draft.isEmpty) return;
    setState(() => saving = true);
    final saved = await widget.onSave(List.of(draft));
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, true);
    } else {
      setState(() => saving = false);
    }
  }

  Widget _result(Product product) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: _ProductResult(
      product: product,
      onTap: saving ? null : () => select(product),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final query = search.text.trim().toLowerCase();
    final recent = widget.recent.where(
      (product) => product.name.toLowerCase().contains(query),
    );
    final recentKeys = recent.map(_productKey).toSet();
    final matches = [
      ...widget.catalog.where(
        (product) => product.name.toLowerCase().contains(query),
      ),
      ...remote,
    ].where((product) => !recentKeys.contains(_productKey(product)));
    final product = selected;
    return PopScope(
      canPop: !saving,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .72,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  children: [
                    Text(
                      widget.meal,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 12),
                    if (draft.isNotEmpty)
                      AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Выбранные продукты',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            for (var i = 0; i < draft.length; i++)
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(draft[i].product.name),
                                subtitle: Text(
                                  '${draft[i].grams} г · ${draft[i].kcal.round()} ккал',
                                ),
                                trailing: IconButton(
                                  tooltip: 'Убрать из списка',
                                  onPressed: saving
                                      ? null
                                      : () => setState(() => draft.removeAt(i)),
                                  icon: const Icon(Icons.close),
                                ),
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: search,
                            enabled: !saving,
                            onChanged: searchChanged,
                            decoration: const InputDecoration(
                              hintText: 'Найти продукт',
                              prefixIcon: Icon(Icons.search),
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: saving ? null : scan,
                          tooltip: 'Сканировать штрихкод',
                          icon: const Icon(Icons.qr_code_scanner),
                        ),
                      ],
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: saving
                            ? null
                            : () async {
                                final code = await showDialog<String>(
                                  context: context,
                                  builder: (_) => const _BarcodeDialog(),
                                );
                                if (mounted && code != null) await lookup(code);
                              },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: _labelInset,
                          ),
                        ),
                        child: const Text('Ввести штрихкод'),
                      ),
                    ),
                    if (product == null)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: saving ? null : createProduct,
                          icon: const Icon(Icons.add),
                          label: const Text('Создать продукт'),
                        ),
                      ),
                    if (loading) const LinearProgressIndicator(),
                    if (searchFailed) ...[
                      Text(
                        'Не удалось загрузить результаты из Open Food Facts.',
                        style: TextStyle(color: context.colors.muted),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: saving
                              ? null
                              : () => searchChanged(search.text),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Повторить поиск'),
                        ),
                      ),
                    ],
                    if (message != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          message!,
                          style: TextStyle(color: context.colors.muted),
                        ),
                      ),
                    if (product != null) ...[
                      AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              product.name,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${product.kcal.round()} ккал на 100 г',
                              style: TextStyle(color: context.colors.muted),
                            ),
                            const SizedBox(height: 8),
                            NutrientBadges(
                              protein: product.protein,
                              fat: product.fat,
                              carbs: product.carbs,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Padding(
                        padding: EdgeInsetsDirectional.only(start: _labelInset),
                        child: Text('Сколько граммов?'),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: grams,
                        enabled: !saving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        onPressed: saving ? null : addToDraft,
                        icon: const Icon(Icons.add),
                        label: const Text('Добавить в список'),
                      ),
                    ] else ...[
                      if (recent.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 8),
                          child: Text(
                            'Недавние',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        for (final item in recent) _result(item),
                      ],
                      if (matches.isEmpty &&
                          recent.isEmpty &&
                          !loading &&
                          !searchFailed &&
                          message == null)
                        const Text('Продукты с полными КБЖУ не найдены.'),
                      for (final item in matches) _result(item),
                      if (remote.isNotEmpty)
                        Text(
                          'Источник: Open Food Facts',
                          style: TextStyle(color: context.colors.muted),
                        ),
                    ],
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: PrimaryButton(
                    text: saving
                        ? 'Сохранение…'
                        : 'Сохранить продукты (${draft.length})',
                    onPressed: saving || draft.isEmpty || product != null
                        ? null
                        : save,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProductResult extends StatelessWidget {
  const _ProductResult({required this.product, required this.onTap});

  final Product product;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final detail = product.brand.isNotEmpty
        ? product.brand
        : product.barcode.isNotEmpty
        ? 'Штрихкод ${product.barcode}'
        : '';
    final secondaryStyle = theme.bodySmall?.copyWith(
      color: context.colors.muted,
    );

    return AppCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: AppCard.radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(product.name, style: theme.titleMedium)),
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right, color: context.colors.green),
                ],
              ),
              if (detail.isNotEmpty) Text(detail, style: secondaryStyle),
              const SizedBox(height: 4),
              Text(
                '${product.kcal.round()} ккал на 100 г',
                style: secondaryStyle,
              ),
              const SizedBox(height: 8),
              NutrientBadges(
                protein: product.protein,
                fat: product.fat,
                carbs: product.carbs,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ManualProductDialog extends StatefulWidget {
  const _ManualProductDialog();

  @override
  State<_ManualProductDialog> createState() => _ManualProductDialogState();
}

class _ManualProductDialogState extends State<_ManualProductDialog> {
  final _form = GlobalKey<FormState>();
  final _amounts = <String, double>{};
  String _name = '';

  double? _parse(String? value) =>
      double.tryParse((value ?? '').trim().replaceAll(',', '.'));

  void _save() {
    final form = _form.currentState!;
    if (!form.validate()) return;
    form.save();
    Navigator.pop(
      context,
      Product(
        id: DateTime.now().microsecondsSinceEpoch,
        name: _name,
        kcal: _amounts['Калории']!,
        protein: _amounts['Белки']!,
        fat: _amounts['Жиры']!,
        carbs: _amounts['Углеводы']!,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Создать продукт'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Название продукта'),
            validator: (value) =>
                (value ?? '').trim().isEmpty ? 'Введите название' : null,
            onSaved: (value) => _name = value!.trim(),
          ),
          const SizedBox(height: 8),
          Text('КБЖУ на 100 г', style: Theme.of(context).textTheme.titleMedium),
          for (final (label, unit, maximum) in [
            ('Калории', 'ккал', 1000),
            ('Белки', 'г', 100),
            ('Жиры', 'г', 100),
            ('Углеводы', 'г', 100),
          ]) ...[
            const SizedBox(height: 10),
            TextFormField(
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textInputAction: label == 'Углеводы'
                  ? TextInputAction.done
                  : TextInputAction.next,
              decoration: InputDecoration(labelText: '$label, $unit'),
              validator: (value) {
                final amount = _parse(value);
                if (amount == null ||
                    !amount.isFinite ||
                    amount < 0 ||
                    amount > maximum) {
                  return 'Введите число от 0 до $maximum';
                }
                return null;
              },
              onSaved: (value) => _amounts[label] = _parse(value)!,
              onFieldSubmitted: label == 'Углеводы' ? (_) => _save() : null,
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(onPressed: _save, child: const Text('Добавить')),
    ],
  );
}

class _BarcodeDialog extends StatefulWidget {
  const _BarcodeDialog();
  @override
  State<_BarcodeDialog> createState() => _BarcodeDialogState();
}

class _BarcodeDialogState extends State<_BarcodeDialog> {
  String code = '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Штрихкод продукта'),
    content: TextField(
      autofocus: true,
      keyboardType: TextInputType.number,
      maxLength: 14,
      onChanged: (value) => setState(() => code = value.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: RegExp(r'^\d{8,14}$').hasMatch(code)
            ? () => Navigator.pop(context, code)
            : null,
        child: const Text('Найти'),
      ),
    ],
  );
}

class _BarcodeScanner extends StatefulWidget {
  const _BarcodeScanner();
  @override
  State<_BarcodeScanner> createState() => _BarcodeScannerState();
}

class _BarcodeScannerState extends State<_BarcodeScanner> {
  bool detected = false;
  final controller = MobileScannerController(
    formats: [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
      BarcodeFormat.itf14,
    ],
  );
  @override
  void dispose() {
    unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Сканирование штрихкода')),
    body: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final window = Rect.fromCenter(
          center: size.center(Offset.zero),
          width: (size.width * .82).clamp(0, 420).toDouble(),
          height: (size.height * .28).clamp(0, 144).toDouble(),
        );
        return MobileScanner(
          controller: controller,
          scanWindow: window,
          overlayBuilder: (context, _) => Stack(
            fit: StackFit.expand,
            children: [
              ScanWindowOverlay(
                controller: controller,
                scanWindow: window,
                borderRadius: BorderRadius.circular(14),
              ),
              Positioned(
                top: window.bottom + 16,
                left: 20,
                right: 20,
                child: const Text(
                  'Поместите штрихкод в рамку',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
          errorBuilder: (context, error) => const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Камера недоступна. Вернитесь назад и введите штрихкод вручную.',
              ),
            ),
          ),
          onDetect: (capture) {
            if (detected || !mounted) return;
            for (final barcode in capture.barcodes) {
              final code = barcode.rawValue;
              if (code != null && RegExp(r'^\d{8,14}$').hasMatch(code)) {
                detected = true;
                Navigator.pop(context, code);
                break;
              }
            }
          },
        );
      },
    ),
  );
}
