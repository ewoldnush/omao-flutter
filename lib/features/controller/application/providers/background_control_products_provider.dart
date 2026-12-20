import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';
import '../../../device/application/control/device_control_actions.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../../../device/domain/models/device_context.dart';
import '../../domain/models/device_connection_status.dart';
import '../../presentation/models/controller_product.dart';
import '../models/background_control_models.dart';
import 'controller_connection_flow.dart';
import 'controller_providers.dart';

/// Read-only display facts; it neither selects the window members nor requests output.
final backgroundControlProductsProvider = Provider<
  List<BackgroundControlProduct>
>((ref) {
  final catalog = ref.watch(deviceConnectionRuntimeCatalogProvider);
  final flow = ref.watch(controllerConnectionFlowProvider);
  final products = <BackgroundControlProduct>[];
  for (final product in ControllerProduct.values) {
    final id = product.productId;
    final view = flow.productView(id, catalog);
    final name = product.pageConfiguration.title;
    if (!view.isConnected || view.device == null) {
      products.add(
        BackgroundControlProduct(
          productId: id,
          displayName: name,
          connectionStatus: view.connectionStatus,
          canControl: false,
          disabledReason:
              view.hasConflictingDevices
                  ? BackgroundControlDisabledReason.productConflict
                  : BackgroundControlDisabledReason.connectionNotReady,
          channels: const [],
        ),
      );
      continue;
    }
    final device = view.device!;
    final selected = ref.watch(controllerProductDeviceContextProvider(id));
    final context = selected.context;
    final contextValue = context?.valueOrNull;
    final validContext =
        !view.hasConflictingDevices &&
        context != null &&
        !context.isLoading &&
        !context.hasError &&
        contextValue is DeviceContextAvailable &&
        contextValue.logicalDeviceId == device.logicalDeviceId &&
        contextValue.product == id &&
        contextValue.capabilitySource ==
            DeviceCapabilitySource.confirmedConnection;
    final capability = validContext ? contextValue.capability : null;
    final target = selected.target;
    final targetValid =
        target is DeviceTargetAvailable &&
        target.product == id &&
        target.target.logicalDeviceId == device.logicalDeviceId &&
        target.target.connectionSessionId == device.connectionSessionId;
    final control = ref.watch(controllerPresetControlStateProvider(id));
    final controlAligned =
        control.target == null ||
        control.target!.logicalDeviceId == device.logicalDeviceId &&
            control.target!.connectionSessionId == device.connectionSessionId;
    final one =
        id == OmaoProductId.omaoOne
            ? ref.watch(oneControllerStateNotifierProvider)
            : null;
    final mio =
        id == OmaoProductId.omaoMio
            ? ref.watch(mioControllerStateNotifierProvider)
            : null;
    final stateAligned =
        one != null
            ? one.logicalDeviceId == device.logicalDeviceId &&
                one.connectionSessionId == device.connectionSessionId
            : mio != null &&
                mio.logicalDeviceId == device.logicalDeviceId &&
                mio.connectionSessionId == device.connectionSessionId;
    final productConflict =
        target is DeviceTargetUnavailable &&
            target.reason == DeviceTargetUnavailableReason.productConflict ||
        contextValue is DeviceContextUnavailable &&
            contextValue.reason ==
                DeviceContextUnavailableReason.conflictingDevices;
    final reason =
        productConflict
            ? BackgroundControlDisabledReason.productConflict
            : switch ((
              validContext,
              context,
              contextValue,
              targetValid,
              stateAligned && controlAligned,
            )) {
              (false, final c, _, _, _) when c == null || c.isLoading =>
                BackgroundControlDisabledReason.contextLoading,
              (false, _, _, _, _) =>
                BackgroundControlDisabledReason.contextFailed,
              (_, _, _, false, _)
                  when target is DeviceTargetUnavailable &&
                      target.reason == DeviceTargetUnavailableReason.outputStopping =>
                BackgroundControlDisabledReason.outputStopping,
              (_, _, _, false, _) =>
                BackgroundControlDisabledReason.targetUnavailable,
              (_, _, _, _, false) =>
                BackgroundControlDisabledReason.controlStateNotAligned,
              _ => null,
            };
    final status =
        controlAligned ? control.status : PresetControlStatus.unavailable;
    final controlReason =
        controlAligned
            ? switch (control.rejectionReason) {
              DeviceOutputRejectionReason.targetUnavailable =>
                BackgroundControlReason.targetUnavailable,
              DeviceOutputRejectionReason.outputDomainUnavailable =>
                BackgroundControlReason.outputDomainUnavailable,
              DeviceOutputRejectionReason.policyRejected =>
                BackgroundControlReason.policyRejected,
              DeviceOutputRejectionReason.safetyStopFailed =>
                BackgroundControlReason.safetyStopFailed,
              null => null,
            }
            : null;
    final channels = <BackgroundControlChannel>[];
    if (capability != null) {
      for (final channel
          in id == OmaoProductId.omaoOne
              ? WaveformChannel.values
              : [WaveformChannel.vibration]) {
        if (!capability.supportsChannel(channel)) continue;
        final intensity =
            !stateAligned
                ? 0
                : one != null
                ? (channel == WaveformChannel.swing
                    ? one.swingIntensity
                    : one.vibrationIntensity)
                : mio!.intensity;
        channels.add(
          BackgroundControlChannel(
            channel: channel,
            intensity: intensity,
            controlStatus: status,
            controlReason:
                status == PresetControlStatus.granted ||
                        status == PresetControlStatus.requesting
                    ? null
                    : controlReason,
          ),
        );
      }
    }
    products.add(
      BackgroundControlProduct(
        productId: id,
        displayName: name,
        connectionStatus: DeviceConnectionStatus.connected,
        logicalDeviceId: device.logicalDeviceId,
        connectionSessionId: device.connectionSessionId,
        canControl: reason == null,
        disabledReason: reason,
        channels: channels,
      ),
    );
  }
  return _ProductList(products);
});

/// List equality prevents semantic no-op rebuilds from notifying consumers.
final class _ProductList extends ListBase<BackgroundControlProduct> {
  _ProductList(Iterable<BackgroundControlProduct> values)
    : _values = List.unmodifiable(values);
  final List<BackgroundControlProduct> _values;
  @override
  int get length => _values.length;
  @override
  set length(int value) => throw UnsupportedError('immutable');
  @override
  BackgroundControlProduct operator [](int index) => _values[index];
  @override
  void operator []=(int index, BackgroundControlProduct value) =>
      throw UnsupportedError('immutable');
  @override
  bool operator ==(Object other) =>
      other is _ProductList && listEquals(_values, other._values);
  @override
  int get hashCode => Object.hashAll(_values);
}
