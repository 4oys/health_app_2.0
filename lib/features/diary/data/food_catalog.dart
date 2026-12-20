import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../health/data/backup_api.dart';
import '../../health/domain/models.dart';

class FoodCatalog {
  static const _productFields =
      'code,product_name,product_name_ru,brands,nutriments';

  final _client = http.Client();

  void close() => _client.close();

  Future<Map<String, dynamic>> _get(
    Uri uri, {
    bool allowMissing = false,
  }) async {
    final response = await _client
        .get(
          uri,
          headers: {
            'User-Agent': 'ANVIA/1.0 (https://github.com/4oys/health_app_2.0)',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (allowMissing && response.statusCode == 404) return {};
    if (response.statusCode != 200) {
      throw const FormatException('Каталог недоступен');
    }
    return jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  }

  Uri _endpoint(String host, String path, Map<String, String> query) {
    final server = BackupApi.endpoint;
    if (server?.scheme == 'https') {
      return server!.replace(path: '/catalog$path', queryParameters: query);
    }
    return Uri.https(host, path, query);
  }

  Future<List<Product>> search(String query) async {
    final data = await _get(
      _endpoint('search.openfoodfacts.org', '/search', {
        'q': query,
        'page_size': '12',
        'langs': 'ru,en',
        'fields': _productFields,
      }),
    );
    final hits = data['hits'];
    if (hits is! List || data['timed_out'] == true && hits.isEmpty) {
      throw const FormatException('Каталог недоступен');
    }
    final products = <String, Product>{};
    for (final hit in hits.whereType<Map<String, dynamic>>()) {
      final product = parseProduct(hit);
      if (product != null) products.putIfAbsent(product.barcode, () => product);
    }
    return products.values.toList();
  }

  Future<Product?> barcode(String code) async {
    final data = await _get(
      _endpoint('world.openfoodfacts.org', '/api/v2/product/$code.json', {
        'fields': _productFields,
      }),
      allowMissing: true,
    );
    final product = data['product'];
    return product is Map<String, dynamic> ? parseProduct(product) : null;
  }

  static Product? parseProduct(Map<String, dynamic> data) {
    final nutrients = data['nutriments'];
    if (nutrients is! Map) return null;
    double? nutrient(String key) {
      final raw = nutrients[key];
      final number = raw is num ? raw.toDouble() : double.tryParse('$raw');
      return number != null && number.isFinite && number >= 0 ? number : null;
    }

    final code = (data['code'] ?? '').toString();
    final name = [data['product_name_ru'], data['product_name']]
        .whereType<String>()
        .map((s) => s.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final rawBrands = data['brands'];
    final brand = switch (rawBrands) {
      String value => value.trim(),
      List values =>
        values
            .whereType<String>()
            .map(
              (value) => value.replaceFirst(RegExp(r'^[a-z]{2}:'), '').trim(),
            )
            .where((value) => value.isNotEmpty)
            .join(', '),
      _ => '',
    };
    final kj = nutrient('energy-kj_100g') ?? nutrient('energy_100g');
    final energy =
        nutrient('energy-kcal_100g') ?? (kj == null ? null : kj / 4.184);
    final protein = nutrient('proteins_100g');
    final fat = nutrient('fat_100g');
    final carbs = nutrient('carbohydrates_100g');
    if (code.isEmpty ||
        name.isEmpty ||
        energy == null ||
        protein == null ||
        fat == null ||
        carbs == null) {
      return null;
    }
    return Product(
      id: int.tryParse(code) ?? code.hashCode,
      name: name,
      kcal: energy,
      protein: protein,
      fat: fat,
      carbs: carbs,
      barcode: code,
      brand: brand,
    );
  }
}
