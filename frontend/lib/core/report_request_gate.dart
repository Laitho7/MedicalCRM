class ReportRequestGate {
  int _generation = 0;
  String? _signature;

  int begin([String? signature]) {
    _signature = signature;
    return ++_generation;
  }

  bool isCurrent(int generation, [String? signature]) =>
      generation == _generation &&
      (signature == null || signature == _signature);
}
