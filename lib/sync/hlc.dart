/// Hybrid logical clock. Its timestamps sort as plain strings, stay close to
/// wall-clock time, and always move forward even when phone clocks disagree.
///
/// Format: `<15-digit millis>-<6-digit counter>-<deviceId>`.
class Hlc {
  int millis;
  int counter;
  final String node;

  Hlc(this.node, {this.millis = 0, this.counter = 0});

  static Hlc parse(String s) {
    final parts = s.split('-');
    return Hlc(
      parts.sublist(2).join('-'),
      millis: int.parse(parts[0]),
      counter: int.parse(parts[1]),
    );
  }

  String pack() =>
      '${millis.toString().padLeft(15, '0')}-${counter.toString().padLeft(6, '0')}-$node';

  /// A fresh timestamp for a local change.
  String tick([int? nowMillis]) {
    final now = nowMillis ?? DateTime.now().millisecondsSinceEpoch;
    if (now > millis) {
      millis = now;
      counter = 0;
    } else {
      counter++;
    }
    return pack();
  }

  /// Moves this clock past a timestamp seen from another device.
  void receive(String remote, [int? nowMillis]) {
    final now = nowMillis ?? DateTime.now().millisecondsSinceEpoch;
    final r = Hlc.parse(remote);
    final m = [now, millis, r.millis].reduce((a, b) => a > b ? a : b);
    if (m == millis && m == r.millis) {
      counter = (counter > r.counter ? counter : r.counter) + 1;
    } else if (m == millis) {
      counter++;
    } else if (m == r.millis) {
      counter = r.counter + 1;
    } else {
      counter = 0;
    }
    millis = m;
  }
}
