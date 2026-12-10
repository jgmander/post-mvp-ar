import 'package:arcore_flutter_plugin/src/arcore_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

typedef PlatformViewCreatedCallback = void Function(int id);

class ArCoreAndroidView extends StatelessWidget {
  final String viewType;
  final PlatformViewCreatedCallback? onPlatformViewCreated;
  final ArCoreViewType arCoreViewType;
  final bool debug;

  const ArCoreAndroidView({
    Key? key,
    required this.viewType,
    this.onPlatformViewCreated,
    this.arCoreViewType = ArCoreViewType.STANDARDVIEW,
    this.debug = false,
  }) : super(key: key);

  Map<String, dynamic> get _creationParams => <String, dynamic>{
        'type': arCoreViewType == ArCoreViewType.AUGMENTEDFACE
            ? 'faces'
            : arCoreViewType == ArCoreViewType.AUGMENTEDIMAGES
                ? 'augmented'
                : 'standard',
        'debug': debug,
      };

  @override
  Widget build(BuildContext context) {
    // Use true Hybrid Composition (initExpensiveAndroidView) for ArSceneView
    // (a SurfaceView) so Flutter never wraps ARCore in a legacy VirtualDisplay
    // SingleViewPresentation Dialog window, and exclude keyboard/IME focus so
    // Gboard's top row and InputConnection stay owned by Flutter TextFields.
    return ExcludeFocus(
      excluding: true,
      child: PlatformViewLink(
        viewType: viewType,
        surfaceFactory: (BuildContext context, PlatformViewController controller) {
          return AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
            hitTestBehavior: PlatformViewHitTestBehavior.opaque,
          );
        },
        onCreatePlatformView: (PlatformViewCreationParams params) {
          return PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: viewType,
            layoutDirection: TextDirection.ltr,
            creationParams: _creationParams,
            creationParamsCodec: const StandardMessageCodec(),
            onFocus: () {},
          )
            ..addOnPlatformViewCreatedListener((int id) {
              params.onPlatformViewCreated(id);
              onPlatformViewCreated?.call(id);
            })
            ..create();
        },
      ),
    );
  }
}
