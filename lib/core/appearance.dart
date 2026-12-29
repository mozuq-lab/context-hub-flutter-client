/// 端末ごとの見た目の好み（明るさと、自分の文の書体）。端末の設定ファイルに残し、Vaultには書かない。
library;

/// 明るさ。はじめは端末の設定に合わせる。
enum HubBrightness {
  auto('自動'),
  light('明るい'),
  dark('暗い');

  const HubBrightness(this.label);
  final String label;
}

/// 自分が書いた文（メモ・現在地・ひとこと）の書体。
enum OwnFont {
  mincho('明朝'),
  gothic('ゴシック');

  const OwnFont(this.label);
  final String label;
}

class HubAppearance {
  const HubAppearance({
    this.brightness = HubBrightness.auto,
    this.font = OwnFont.mincho,
  });

  final HubBrightness brightness;
  final OwnFont font;

  HubAppearance copyWith({HubBrightness? brightness, OwnFont? font}) =>
      HubAppearance(
        brightness: brightness ?? this.brightness,
        font: font ?? this.font,
      );

  bool get isDefault => this == const HubAppearance();

  Map<String, Object?> toJson() => {
    if (brightness != HubBrightness.auto) 'brightness': brightness.name,
    if (font != OwnFont.mincho) 'font': font.name,
  };

  /// 知らない値・壊れた値は、はじめの設定として扱う。
  static HubAppearance fromJson(Object? value) {
    if (value is! Map) return const HubAppearance();
    return HubAppearance(
      brightness:
          HubBrightness.values.asNameMap()[value['brightness']] ??
          HubBrightness.auto,
      font: OwnFont.values.asNameMap()[value['font']] ?? OwnFont.mincho,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HubAppearance &&
      other.brightness == brightness &&
      other.font == font;

  @override
  int get hashCode => Object.hash(brightness, font);
}
