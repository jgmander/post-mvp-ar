import 'package:arcore_flutter_plugin/src/arcore_view.dart';
import 'package:flutter/material.dart';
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

  @override
  Widget build(BuildContext context) {
    // Use texture-backed AndroidView (SingleViewPresentation / VirtualDisplay)
    // so Sceneform 1.13's ArSceneView (a SurfaceView whose ViewAttachmentManager
    // attaches a TYPE_APPLICATION_PANEL sub-window) always gets a valid window
    // token and never collides with Skia's FlutterSurfaceView under
    // EnableImpeller=false, while ExcludeFocus + Scaffold(resizeToAvoidBottomInset: false)
    // prevent VirtualDisplay resizes or Gboard top-row focus theft.
    return ExcludeFocus(
      excluding: true,
      child: AndroidView(
        viewType: viewType,
        onPlatformViewCreated: onPlatformViewCreated,
        creationParams: <String, dynamic>{
          'type': arCoreViewType == ArCoreViewType.AUGMENTEDFACE
              ? 'faces'
              : arCoreViewType == ArCoreViewType.AUGMENTEDIMAGES
                  ? 'augmented'
                  : 'standard',
          'debug': debug,
        },
        creationParamsCodec: const StandardMessageCodec(),
      ),
    );
  }
}
