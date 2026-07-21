/// Per-peer inbound rate limit (spec §7 abuse resistance).
class TokenBucket {
  final double ratePerSecond;
  final double burst;
  final DateTime Function() _clock;

  double _tokens;
  DateTime _lastRefill;

  TokenBucket({
    this.ratePerSecond = 20,
    this.burst = 40,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _tokens = burst,
        _lastRefill = (clock ?? DateTime.now)();

  bool allow() {
    final now = _clock();
    final elapsed =
        now.difference(_lastRefill).inMicroseconds / 1e6;
    _lastRefill = now;
    _tokens = (_tokens + elapsed * ratePerSecond).clamp(0, burst);
    if (_tokens >= 1) {
      _tokens -= 1;
      return true;
    }
    return false;
  }
}
