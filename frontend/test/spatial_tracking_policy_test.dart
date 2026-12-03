import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/post.dart';
import 'package:frontend/theme/app_theme.dart';
import 'package:frontend/utils/spatial_tracking_policy.dart';

void main() {
  group('SpatialTrackingPolicy (Open-Sky & Facade Tiers)', () {
    test('locks into Precision Facade mode immediately when accuracy <= 3.0m', () {
      expect(
        SpatialTrackingPolicy.evaluateTier(
          accuracyMeters: 0.4,
          scanSeconds: 0,
          isNavigating: false,
        ),
        SpatialLockTier.precisionFacade,
      );
      expect(
        SpatialTrackingPolicy.evaluateTier(
          accuracyMeters: 3.0,
          scanSeconds: 1,
          isNavigating: false,
        ),
        SpatialLockTier.precisionFacade,
      );
    });

    test('waits 4s for urban facades before unlocking Open-Sky GPS mode (3m < acc <= 20m)', () {
      // Ticks 1-3 on a golf course fairway (~6.5m GPS accuracy): brief urban facade check
      expect(
        SpatialTrackingPolicy.evaluateTier(
          accuracyMeters: 6.5,
          scanSeconds: 2,
          isNavigating: false,
        ),
        SpatialLockTier.acquiring,
      );
      // Tick 4+: unlocks Open-Sky GPS mode with zero blocking modal
      final tierAt4s = SpatialTrackingPolicy.evaluateTier(
        accuracyMeters: 6.5,
        scanSeconds: 4,
        isNavigating: false,
      );
      expect(tierAt4s, SpatialLockTier.openSkyGps);
      expect(SpatialTrackingPolicy.canDropPosts(tierAt4s), isTrue);
    });

    test('unlocks Open-Sky GPS mode immediately when navigating back to a saved post', () {
      final tier = SpatialTrackingPolicy.evaluateTier(
        accuracyMeters: 8.2,
        scanSeconds: 1,
        isNavigating: true,
      );
      expect(tier, SpatialLockTier.openSkyGps);
      expect(SpatialTrackingPolicy.canRenderNearbyPosts(8.2), isTrue);
    });

    test('renders nearby Sky Balloons immediately whenever accuracy <= 25m', () {
      expect(SpatialTrackingPolicy.canRenderNearbyPosts(0.5), isTrue);
      expect(SpatialTrackingPolicy.canRenderNearbyPosts(9.4), isTrue);
      expect(SpatialTrackingPolicy.canRenderNearbyPosts(25.0), isTrue);
      expect(SpatialTrackingPolicy.canRenderNearbyPosts(28.0), isFalse);
      expect(SpatialTrackingPolicy.canRenderNearbyPosts(null), isFalse);
    });

    test('surfaces non-blocking poorGps state only when accuracy > 20m for 15s+', () {
      expect(
        SpatialTrackingPolicy.evaluateTier(
          accuracyMeters: 42.0,
          scanSeconds: 10,
          isNavigating: false,
        ),
        SpatialLockTier.acquiring,
      );
      final degraded = SpatialTrackingPolicy.evaluateTier(
        accuracyMeters: 42.0,
        scanSeconds: 15,
        isNavigating: false,
      );
      expect(degraded, SpatialLockTier.poorGps);
      expect(SpatialTrackingPolicy.canDropPosts(degraded), isFalse);
    });

    test('enforces Rule 1 and Rule 3 terrain-relative altitude guard', () {
      expect(
        SpatialTrackingPolicy.sanitizeTerrainAltitudeOffset(
          storedAltitude: -14.2,
          postType: 'balloon',
        ),
        AppSizes.balloonAltitude,
      );
      expect(
        SpatialTrackingPolicy.sanitizeTerrainAltitudeOffset(
          storedAltitude: -9.5,
          postType: 'pin',
        ),
        AppSizes.pinAltitude,
      );
      expect(
        SpatialTrackingPolicy.sanitizeTerrainAltitudeOffset(
          storedAltitude: 15.0,
          postType: 'balloon',
        ),
        15.0,
      );
    });
  });

  group('Post.isLive24h badge accuracy', () {
    test('marks 24-hour Today posts as live24h and excludes legacy 90-day v1.0 posts', () {
      final now = DateTime.utc(2026, 12, 3, 16, 0);
      final todayPost = Post(
        latitude: 34.1520,
        longitude: -118.1658,
        altitude: 15.0,
        messageContent: 'Parked here',
        creatorId: 'u1',
        visibilityType: '1-to-many',
        postType: 'balloon',
        isPermanent: false,
        createdAt: now,
        expiresAt: now.add(const Duration(hours: 24)),
      );
      expect(todayPost.isLive24h, isTrue);

      final legacy90DayPost = Post.fromJson({
        'id': 'jUJal0KbWeWV1XsA2Lmx',
        'latitude': 33.976,
        'longitude': -118.417,
        'altitude': 15.0,
        'caption': 'hidden playground!',
        'creator_id': 'u0',
        'post_type': 'balloon',
        'created_at': '2026-11-22T16:17:47Z',
        'expires_at': '2027-02-20T16:00:00Z',
      });
      expect(legacy90DayPost.isLive24h, isFalse);

      final foreverPost = Post(
        latitude: 33.977,
        longitude: -118.418,
        altitude: 1.4,
        messageContent: 'cauliflower tacos are amazing',
        creatorId: 'u1',
        visibilityType: '1-to-many',
        isPermanent: true,
        expiresAt: Post.permanentSentinel,
      );
      expect(foreverPost.isLive24h, isFalse);
    });
  });
}
