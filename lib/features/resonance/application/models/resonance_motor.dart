import '../../../../core/devices/models/omao_product_id.dart';

/// Stable identity of one product motor shown by the Resonance controls.
///
/// This is deliberately not [WaveformChannel]. A ONE vibration motor and the
/// future MIO suction motor have different product/output contracts even if a
/// UI control happens to look the same.
enum ResonanceMotorId {
  oneSwing(
    product: OmaoProductId.omaoOne,
    title: 'OMAO-ONE 摇摆',
    semanticsKey: 'one-swing',
  ),
  oneVibration(
    product: OmaoProductId.omaoOne,
    title: 'OMAO-ONE 震动',
    semanticsKey: 'one-vibration',
  ),
  mioSuction(
    product: OmaoProductId.omaoMio,
    title: 'OMAO-MIO 吮吸',
    semanticsKey: 'mio-suction',
  );

  const ResonanceMotorId({
    required this.product,
    required this.title,
    required this.semanticsKey,
  });

  final OmaoProductId product;
  final String title;
  final String semanticsKey;
}

/// Declarative UI contract for one active Resonance motor.
class ResonanceMotorDescriptor {
  const ResonanceMotorDescriptor(this.id);

  final ResonanceMotorId id;

  OmaoProductId get product => id.product;
  String get title => id.title;
  String get semanticsKey => id.semanticsKey;

  /// Every declared motor has its own preset UI state. Output availability is
  /// deliberately tracked by the control read model instead: MIO must not be
  /// treated as a ONE output channel while its profile encoder is pending.
  bool get isControlImplemented => switch (id) {
    ResonanceMotorId.oneSwing ||
    ResonanceMotorId.oneVibration ||
    ResonanceMotorId.mioSuction => true,
  };
}

const resonanceMotorDescriptors = <ResonanceMotorDescriptor>[
  ResonanceMotorDescriptor(ResonanceMotorId.oneSwing),
  ResonanceMotorDescriptor(ResonanceMotorId.oneVibration),
  ResonanceMotorDescriptor(ResonanceMotorId.mioSuction),
];
