import '../../../../core/devices/models/omao_product_id.dart';

/// A product variant as it is presented by the controller UI.
///
/// This is deliberately separate from [OmaoProductId]: the latter is the
/// stable Device-domain identity used by storage and connection history,
/// whereas this type owns only presentation decisions.
enum ControllerProduct {
  omaoOne(
    productId: OmaoProductId.omaoOne,
    pageConfiguration: ControllerProductPageConfiguration(
      title: 'OMAO-ONE',
      description: '双电机控制器',
      semanticLabel: 'OMAO-ONE 双电机控制器',
      motorCardCount: 2,
    ),
  ),
  omaoMio(
    productId: OmaoProductId.omaoMio,
    pageConfiguration: ControllerProductPageConfiguration(
      title: 'OMAO-MIO',
      description: '单电机控制器',
      semanticLabel: 'OMAO-MIO 单电机控制器',
      motorCardCount: 1,
    ),
  );

  const ControllerProduct({
    required this.productId,
    required this.pageConfiguration,
  });

  final OmaoProductId productId;
  final ControllerProductPageConfiguration pageConfiguration;

  static ControllerProduct fromOmaoProductId(OmaoProductId productId) =>
      switch (productId) {
        OmaoProductId.omaoOne => ControllerProduct.omaoOne,
        OmaoProductId.omaoMio => ControllerProduct.omaoMio,
      };
}

/// Static UI metadata for one [ControllerProduct] page.
///
/// Product-specific image paths and interactive controls intentionally do not
/// belong here until the MIO visual design and control protocol are available.
class ControllerProductPageConfiguration {
  const ControllerProductPageConfiguration({
    required this.title,
    required this.description,
    required this.semanticLabel,
    required this.motorCardCount,
  });

  final String title;
  final String description;
  final String semanticLabel;
  final int motorCardCount;
}
