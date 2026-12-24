/// Checked non-negative signed 64-bit arithmetic for import budgets.
abstract final class ImportBudgetArithmetic {
  static const int maxValue = 9223372036854775807;
  static const int mib = 1048576;

  static int value(BigInt input) {
    if (input.isNegative || input > BigInt.from(maxValue)) {
      throw const ImportBudgetValueOutOfRange();
    }
    return input.toInt();
  }

  static int unsignedLittleEndian(List<int> bytes) {
    var n = BigInt.zero;
    for (var i = bytes.length - 1; i >= 0; i--) {
      final byte = bytes[i];
      if (byte < 0 || byte > 255) throw const ImportBudgetValueOutOfRange();
      n = (n << 8) | BigInt.from(byte);
    }
    return value(n);
  }

  static int _checked(int input) => value(BigInt.from(input));

  static int add(int a, int b) {
    _checked(a);
    _checked(b);
    if (a > maxValue - b) {
      throw ImportBudgetArithmeticOverflow(expression: 'add', operands: [a, b]);
    }
    return a + b;
  }

  static int sum(Iterable<int> values) {
    var total = 0;
    for (final item in values) {
      total = add(total, item);
    }
    return total;
  }

  static int multiply(int a, int b) {
    _checked(a);
    _checked(b);
    if (b != 0 && a > maxValue ~/ b) {
      throw ImportBudgetArithmeticOverflow(
        expression: 'multiply',
        operands: [a, b],
      );
    }
    return a * b;
  }

  static int subtract(int a, int b) {
    _checked(a);
    _checked(b);
    if (b > a) throw const ImportBudgetLedgerInvalid();
    return a - b;
  }

  static int ceilDiv(int numerator, int denominator) {
    _checked(numerator);
    _checked(denominator);
    if (denominator == 0) throw const ImportBudgetValueOutOfRange();
    final quotient = numerator ~/ denominator;
    return numerator % denominator == 0 ? quotient : add(quotient, 1);
  }

  static int alignMiB(int bytes) => multiply(ceilDiv(bytes, mib), mib);

  static int ceilRatioProduct(List<int> factors, List<int> divisors) {
    var numerator = BigInt.one;
    var denominator = BigInt.one;
    for (final factor in factors) {
      numerator *= BigInt.from(_checked(factor));
    }
    for (final divisor in divisors) {
      _checked(divisor);
      if (divisor == 0) throw const ImportBudgetValueOutOfRange();
      denominator *= BigInt.from(divisor);
    }
    final result =
        (numerator ~/ denominator) +
        (numerator % denominator == BigInt.zero ? BigInt.zero : BigInt.one);
    if (result > BigInt.from(maxValue)) {
      throw ImportBudgetArithmeticOverflow(
        expression: 'ceilRatioProduct',
        operands: [...factors, ...divisors],
      );
    }
    return result.toInt();
  }

  static int headroom(int bytes) {
    _checked(bytes);
    if (bytes == 0) return 0;
    final percentage = ceilDiv(bytes, 20);
    const minimum = 256 * mib;
    return percentage > minimum ? percentage : minimum;
  }
}

class ImportBudgetValueOutOfRange implements Exception {
  const ImportBudgetValueOutOfRange();
}

class ImportBudgetArithmeticOverflow implements Exception {
  const ImportBudgetArithmeticOverflow({
    this.expression,
    this.operands = const [],
    this.stage,
    this.volumeKey,
    this.memberId,
    this.bindingId,
  });

  final String? expression;
  final List<int> operands;
  final String? stage;
  final String? volumeKey;
  final String? memberId;
  final String? bindingId;

  ImportBudgetArithmeticOverflow withContext({
    String? stage,
    String? volumeKey,
    String? memberId,
    String? bindingId,
  }) => ImportBudgetArithmeticOverflow(
    expression: expression,
    operands: operands,
    stage: stage ?? this.stage,
    volumeKey: volumeKey ?? this.volumeKey,
    memberId: memberId ?? this.memberId,
    bindingId: bindingId ?? this.bindingId,
  );
}

class ImportBudgetLedgerInvalid implements Exception {
  const ImportBudgetLedgerInvalid();
}
