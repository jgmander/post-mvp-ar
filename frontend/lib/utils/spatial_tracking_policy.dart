import '../theme/app_theme.dart';

/// Two-tier spatial localization states for Post AR:
/// - [precisionFacade]: <= 3.0m Street View VPS / LiDAR lock (enables Building & Object Stickers + Pins + Balloons).
/// - [openSkyGps]: 3.0m < accuracy <= 20.0m open outdoor GPS + Compass + Global Terrain DEM lock
///   (golf courses, stadium tailgate lots, parks, beaches, festivals).
/// - [acquiring]: initial sensor / facade scan window.
/// - [poorGps]: > 20.0m sustained accuracy (indoors / underground garage).
enum SpatialLockTier {
  acquiring,
  precisionFacade,
  openSkyGps,
  poorGps,
}

class SpatialTrackingPolicy {
  SpatialTrackingPolicy._();

  /// Sub-3m horizontal accuracy required for flush storefront Building Stickers.
  static const double precisionCeilingMeters = 3.0;

  /// Outdoor GPS + Compass + Terrain DEM ceiling for Open-Sky Mode (fairways, parking lots, parks).
  static const double openSkyCeilingMeters = 20.0;

  /// Maximum horizontal accuracy at which existing nearby posts (especially 15m Sky Balloons)
  /// are resolved on terrain so returning users immediately spot their beacon.
  static const double renderCeilingMeters = 25.0;

  /// Brief urban grace period (seconds) to let Street View VPS lock onto <3m facades first
  /// before transitioning into Open-Sky GPS Mode on open fields/lots.
  static const int facadeScanGraceSeconds = 4;

  /// Seconds of >20m indoor/blocked GPS before surfacing a non-blocking 2D Map hint.
  static const int poorGpsHintSeconds = 15;

  static SpatialLockTier evaluateTier({
    required double? accuracyMeters,
    required int scanSeconds,
    required bool isNavigating,
  }) {
    if (accuracyMeters == null || accuracyMeters <= 0 || accuracyMeters >= 900.0) {
      return scanSeconds >= poorGpsHintSeconds
          ? SpatialLockTier.poorGps
          : SpatialLockTier.acquiring;
    }

    if (accuracyMeters <= precisionCeilingMeters) {
      return SpatialLockTier.precisionFacade;
    }

    if (accuracyMeters <= openSkyCeilingMeters) {
      if (isNavigating || scanSeconds >= facadeScanGraceSeconds) {
        return SpatialLockTier.openSkyGps;
      }
      return SpatialLockTier.acquiring;
    }

    return scanSeconds >= poorGpsHintSeconds
        ? SpatialLockTier.poorGps
        : SpatialLockTier.acquiring;
  }

  static bool canRenderNearbyPosts(double? accuracyMeters) {
    if (accuracyMeters == null) return false;
    return accuracyMeters > 0.0 && accuracyMeters <= renderCeilingMeters;
  }

  static bool canDropPosts(SpatialLockTier tier) {
    return tier == SpatialLockTier.precisionFacade ||
        tier == SpatialLockTier.openSkyGps;
  }

  /// Enforces RULE 1 & RULE 3: post altitudes are strictly terrain-relative offsets in meters,
  /// clamping legacy negative WGS-84 altitudes safely.
  static double sanitizeTerrainAltitudeOffset({
    required double storedAltitude,
    required String postType,
  }) {
    if (storedAltitude < 0) {
      return postType == 'balloon' ? AppSizes.balloonAltitude : AppSizes.pinAltitude;
    }
    return storedAltitude;
  }
}
