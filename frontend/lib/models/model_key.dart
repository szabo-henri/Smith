/// The two Ollama models JARVIS routes between (mirrors the backend's
/// `llm/models_registry.py` — "fast" and "deep" are the wire values sent
/// over the WebSocket).
enum ModelKey {
  fast('fast', 'Rapide', 'Qwen2.5-Coder 14B'),
  deep('deep', 'Approfondi', 'Qwen3-Coder 30B');

  const ModelKey(this.wireValue, this.displayName, this.modelLabel);

  /// Value sent to / received from the backend (`"fast"` or `"deep"`).
  final String wireValue;

  /// Short label for the model selector ("Rapide" / "Approfondi").
  final String displayName;

  /// Full model name, shown for transparency about which model answered.
  final String modelLabel;

  static ModelKey? fromWire(String? value) {
    for (final key in ModelKey.values) {
      if (key.wireValue == value) return key;
    }
    return null;
  }
}
