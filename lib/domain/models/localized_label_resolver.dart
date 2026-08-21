class LocalizedLabelResolution {
  const LocalizedLabelResolution({
    required this.displayName,
    required this.usedFallback,
    this.requestedLocale,
    this.fallbackLocale,
  });

  final String displayName;
  final bool usedFallback;
  final String? requestedLocale;
  final String? fallbackLocale;
}

mixin LocalizedLabelResolver {
  String get name;
  Map<String, String> get localizedLabels;

  String label([String? locale]) =>
      locale == null ? name : localizedLabels[locale] ?? name;

  LocalizedLabelResolution resolveLabel({
    String? locale,
    String? defaultLocale,
  }) {
    final requestedLocale = locale?.trim();
    if (requestedLocale != null && requestedLocale.isNotEmpty) {
      return _resolveWithRequested(requestedLocale, defaultLocale);
    }
    final fallbackLocale = defaultLocale?.trim();
    return LocalizedLabelResolution(
      displayName: _labelFor(fallbackLocale) ?? name,
      usedFallback: false,
      requestedLocale: fallbackLocale,
    );
  }

  LocalizedLabelResolution _resolveWithRequested(
    String requestedLocale,
    String? defaultLocale,
  ) {
    final requestedLabel = _labelFor(requestedLocale);
    if (requestedLabel != null) {
      return LocalizedLabelResolution(
        displayName: requestedLabel,
        usedFallback: false,
        requestedLocale: requestedLocale,
      );
    }
    final fallbackLocale = defaultLocale?.trim();
    final fallbackLabel = _labelFor(fallbackLocale);
    if (fallbackLabel != null && fallbackLocale != requestedLocale) {
      return LocalizedLabelResolution(
        displayName: fallbackLabel,
        usedFallback: true,
        requestedLocale: requestedLocale,
        fallbackLocale: fallbackLocale,
      );
    }
    return LocalizedLabelResolution(
      displayName: name,
      usedFallback: true,
      requestedLocale: requestedLocale,
      fallbackLocale: fallbackLocale,
    );
  }

  String? _labelFor(String? locale) {
    if (locale == null || locale.isEmpty) {
      return null;
    }
    final label = localizedLabels[locale]?.trim();
    return label == null || label.isEmpty ? null : label;
  }
}

List<String> resolveEffectiveSupportedLocales(
  String defaultLocale,
  List<String> supportedLocales,
) {
  final locales = <String>[];
  final normalizedDefaultLocale = defaultLocale.trim();
  if (normalizedDefaultLocale.isNotEmpty) {
    locales.add(normalizedDefaultLocale);
  }
  for (final locale in supportedLocales) {
    final normalized = locale.trim();
    if (normalized.isEmpty || locales.contains(normalized)) {
      continue;
    }
    locales.add(normalized);
  }
  return locales;
}
