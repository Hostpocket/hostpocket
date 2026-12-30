class Dictation {
  static bool get supported => false;

  /// Starts listening; returns false if it couldn't.
  static bool start({
    required void Function(String finalText) onFinal,
    void Function(String partial)? onPartial,
    void Function()? onEnd,
    void Function(String error)? onError,
  }) =>
      false;

  static void stop() {}
}
