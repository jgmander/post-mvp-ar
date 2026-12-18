import math
import os
import re
from services import geohash_util as geohash
from concurrent.futures import ThreadPoolExecutor, as_completed
from typing import Optional
from google.cloud import firestore
from google.cloud.firestore_v1.base_query import FieldFilter
from models.post import PERMANENT_EXPIRES_AT
from datetime import datetime, timedelta, timezone

_SAFE_DOC_ID_RE = re.compile(r"^[A-Za-z0-9_-]{6,48}$")

PROJECT_ID = os.environ.get("GOOGLE_CLOUD_PROJECT", "dbomar-post-mvp")

try:
    db = firestore.Client(project=PROJECT_ID)
except Exception as e:
    print(f"Failed to initialize Firestore: {e}")
    db = None

COLLECTION_NAME = "posts"
AR_LOGS_COLLECTION = "ar_logs"
USERS_COLLECTION = "users"

# GeoHash precision levels:
#   precision=5 -> ~4.9km x 4.9km cell (good for neighborhood queries)
#   precision=7 -> ~153m x 153m cell (good for precise post placement)
GEOHASH_STORE_PRECISION = 7   # Written on each post document
GEOHASH_QUERY_PRECISION = 5   # Used to build the 9-tile bounding box


def _ensure_utc(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    if isinstance(dt, str):
        try:
            dt = datetime.fromisoformat(dt.replace("Z", "+00:00"))
        except ValueError:
            return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _is_post_active(post: dict, now_utc: datetime) -> bool:
    if post.get("is_permanent") is True:
        return True
    exp = _ensure_utc(post.get("expires_at"))
    if exp is None:
        return True
    if exp.year >= 2090:
        return True
    return exp > now_utc


def _hours_remaining(post: dict, now_utc: datetime) -> Optional[int]:
    if post.get("is_permanent") is True:
        return None
    exp = _ensure_utc(post.get("expires_at"))
    if exp is None or exp.year >= 2090:
        return None
    delta_hours = (exp - now_utc).total_seconds() / 3600.0
    if delta_hours <= 0:
        return 0
    return max(1, int(math.ceil(delta_hours)))


def _haversine_meters(lat1: float, lng1: float, lat2: float, lng2: float) -> int:
    r = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    dist = 2 * r * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))
    return int(round(dist / 10.0) * 10)


def _sanitize_public_preview(post: dict, now_utc: datetime, ref_lat: Optional[float] = None, ref_lng: Optional[float] = None) -> dict:
    is_perm = bool(post.get("is_permanent"))
    exp = _ensure_utc(post.get("expires_at"))
    if exp is not None and exp.year >= 2090:
        is_perm = True

    approx_dist = None
    if ref_lat is not None and ref_lng is not None:
        try:
            approx_dist = _haversine_meters(
                ref_lat,
                ref_lng,
                float(post.get("latitude", 0.0)),
                float(post.get("longitude", 0.0)),
            )
        except Exception:
            approx_dist = None

    return {
        "id": post.get("id", ""),
        "caption": post.get("caption") or post.get("message_content") or "",
        "place_name": post.get("place_name"),
        "place_category": post.get("place_category"),
        "post_type": post.get("post_type") or "pin",
        "anchor_surface": post.get("anchor_surface"),
        "is_permanent": is_perm,
        "hours_remaining": None if is_perm else _hours_remaining(post, now_utc),
        "approx_distance_m": approx_dist,
        "cta_text": post.get("cta_text"),
    }


def get_existing_post_if_owned(client_post_id: Optional[str], caller_uid: str) -> Optional[dict]:
    """Returns an already-created post if client_post_id exists and belongs to caller_uid."""
    if not db or not client_post_id or not _SAFE_DOC_ID_RE.match(client_post_id):
        return None
    doc_ref = db.collection(COLLECTION_NAME).document(client_post_id)
    snap = doc_ref.get()
    if not snap.exists:
        return None
    data = snap.to_dict()
    if data.get("creator_id") == caller_uid or data.get("owner_id") == caller_uid:
        data["id"] = snap.id
        return data
    return None


def create_post(post_data: dict) -> dict:
    if not db:
        raise Exception("Firestore client not initialized")

    requested_id = post_data.pop("client_post_id", None)
    caller_uid = post_data.get("creator_id")
    if requested_id and _SAFE_DOC_ID_RE.match(requested_id):
        existing = get_existing_post_if_owned(requested_id, caller_uid)
        if existing is not None:
            return existing
        doc_ref = db.collection(COLLECTION_NAME).document(requested_id)
    else:
        doc_ref = db.collection(COLLECTION_NAME).document()

    lat = post_data.get("latitude", 0.0)
    lng = post_data.get("longitude", 0.0)
    post_data["geohash"] = geohash.encode(lat, lng, precision=GEOHASH_STORE_PRECISION)

    if post_data.get("is_permanent"):
        # Store far-future sentinel so v1.0 clients filtering `expires_at > now`
        # continue to see permanent posts with zero breaking changes.
        post_data["expires_at"] = PERMANENT_EXPIRES_AT
    else:
        exp = _ensure_utc(post_data.get("expires_at"))
        post_data["expires_at"] = exp or (datetime.now(timezone.utc) + timedelta(hours=24))

    full_data = {
        **post_data,
        "id": doc_ref.id,
        "created_at": datetime.now(timezone.utc),
        "unique_views": 0,
    }

    doc_ref.set(full_data)
    return full_data


def get_nearby_posts(
    lat: float,
    lng: float,
    radius_km: float = 1.0,
    include_expired: bool = False,
) -> list:
    """
    Queries Firestore using a GeoHash 9-tile bounding box strategy.
    Filters out expired posts in memory so no extra composite index is required.
    """
    if not db:
        raise Exception("Firestore client not initialized")

    center_hash = geohash.encode(lat, lng, precision=GEOHASH_QUERY_PRECISION)
    neighbors = geohash.neighbors(center_hash)
    hashes_to_query = [center_hash] + neighbors

    def query_tile(tile_hash: str) -> list:
        hash_end = tile_hash + "~"
        try:
            docs = (
                db.collection(COLLECTION_NAME)
                .where(filter=FieldFilter("is_flagged", "==", False))
                .where(filter=FieldFilter("geohash", ">=", tile_hash))
                .where(filter=FieldFilter("geohash", "<=", hash_end))
                .limit(50)
                .stream()
            )
            items = []
            for doc in docs:
                d = doc.to_dict()
                if "id" not in d or not d["id"]:
                    d["id"] = doc.id
                items.append(d)
            return items
        except Exception as e:
            print(f"GeoHash tile query failed for {tile_hash}: {e}")
            return []

    results = []
    seen_ids = set()
    now_utc = datetime.now(timezone.utc)

    with ThreadPoolExecutor(max_workers=9) as executor:
        futures = {executor.submit(query_tile, h): h for h in hashes_to_query}
        for future in as_completed(futures):
            for post in future.result():
                post_id = post.get("id")
                if post_id and post_id not in seen_ids:
                    if not include_expired and not _is_post_active(post, now_utc):
                        continue
                    seen_ids.add(post_id)
                    results.append(post)

    return results


def get_public_post_preview(post_id: str) -> Optional[dict]:
    """Returns a privacy-sanitized public preview for a single post on get-post.co/scan."""
    if not db or not post_id or not _SAFE_DOC_ID_RE.match(post_id):
        return None
    snap = db.collection(COLLECTION_NAME).document(post_id).get()
    if not snap.exists:
        return None
    data = snap.to_dict()
    data["id"] = snap.id
    now_utc = datetime.now(timezone.utc)
    if data.get("is_flagged") is True or data.get("is_safe") is False:
        return None
    if not _is_post_active(data, now_utc):
        return None
    return _sanitize_public_preview(data, now_utc)


def get_public_nearby_previews(lat: float, lng: float, limit: int = 8) -> list:
    """Returns up to `limit` sanitized active public post previews near (lat, lng)."""
    posts = get_nearby_posts(lat=lat, lng=lng, radius_km=1.5, include_expired=False)
    now_utc = datetime.now(timezone.utc)
    previews = []
    for p in posts:
        if p.get("is_flagged") is True or p.get("is_safe") is False:
            continue
        caption = (p.get("caption") or p.get("message_content") or "").strip()
        if not caption:
            continue
        previews.append(_sanitize_public_preview(p, now_utc, ref_lat=lat, ref_lng=lng))

    previews.sort(key=lambda item: item.get("approx_distance_m") if item.get("approx_distance_m") is not None else 999999)
    return previews[: max(1, min(limit, 16))]


def increment_views(post_id: str) -> bool:
    if not db:
        return False
    doc_ref = db.collection(COLLECTION_NAME).document(post_id)
    doc_ref.update({"unique_views": firestore.Increment(1)})
    return True


def update_post(
    post_id: str,
    caller_uid: str,
    updates: dict,
    claim_from_uid: Optional[str] = None,
):
    """
    Updates a post if owned by caller_uid (or recently created by claim_from_uid
    when upgrading an anonymous session to an existing Google/Apple account).
    Returns:
      None  - post not found
      False - caller does not own the post
      dict  - updated post dictionary
    """
    if not db:
        raise Exception("Firestore client not initialized")

    doc_ref = db.collection(COLLECTION_NAME).document(post_id)
    doc = doc_ref.get()
    if not doc.exists:
        return None

    data = doc.to_dict()
    owner_id = data.get("owner_id") or data.get("creator_id")

    is_owner = owner_id == caller_uid or data.get("creator_id") == caller_uid
    is_valid_claim = False
    if not is_owner and claim_from_uid and (
        owner_id == claim_from_uid or data.get("creator_id") == claim_from_uid
    ):
        created_at = _ensure_utc(data.get("created_at"))
        if created_at and (datetime.now(timezone.utc) - created_at) <= timedelta(hours=24):
            is_valid_claim = True

    if not is_owner and not is_valid_claim:
        return False

    patch = {}
    if is_valid_claim:
        patch["owner_id"] = caller_uid

    if "caption" in updates and updates["caption"] is not None:
        patch["caption"] = updates["caption"]
    if "cta_text" in updates:
        patch["cta_text"] = updates["cta_text"]
    if "cta_action" in updates:
        patch["cta_action"] = updates["cta_action"]
    if "action_url" in updates and updates["action_url"] is not None:
        patch["action_url"] = updates["action_url"]

    # RULE 1: Strictly terrain-relative altitude offsets in meters (never GPS altitude)
    if "post_type" in updates and updates["post_type"] in ("pin", "balloon"):
        new_type = updates["post_type"]
        patch["post_type"] = new_type
        if "altitude" in updates and updates["altitude"] is not None:
            patch["altitude"] = max(0.0, min(float(updates["altitude"]), 30.0))
        elif new_type == "balloon":
            patch["altitude"] = 15.0
        elif float(data.get("altitude", 1.35)) >= 10.0 or float(data.get("altitude", 1.35)) < 0.0:
            patch["altitude"] = 1.35

    if updates.get("is_permanent") is True:
        patch["is_permanent"] = True
        patch["expires_at"] = PERMANENT_EXPIRES_AT
    elif updates.get("is_permanent") is False:
        patch["is_permanent"] = False
        exp = _ensure_utc(updates.get("expires_at"))
        patch["expires_at"] = exp or (datetime.now(timezone.utc) + timedelta(hours=24))
    elif "expires_at" in updates and updates["expires_at"] is not None:
        patch["expires_at"] = _ensure_utc(updates["expires_at"])

    if patch:
        doc_ref.update(patch)
        data.update(patch)

    data["id"] = doc.id
    return data


def delete_post(post_id: str, caller_uid: str):
    """
    Deletes a post if it exists and belongs to the caller.
    Returns:
      None  - post not found
      False - caller does not own the post
      True  - deleted successfully
    """
    if not db:
        raise Exception("Firestore client not initialized")
    doc_ref = db.collection(COLLECTION_NAME).document(post_id)
    doc = doc_ref.get()
    if not doc.exists:
        return None
    data = doc.to_dict()
    owner_id = data.get("owner_id") or data.get("creator_id")
    if owner_id != caller_uid and data.get("creator_id") != caller_uid:
        return False
    doc_ref.delete()
    return True


def delete_user_posts(caller_uid: str) -> int:
    """Deletes all posts owned or created by caller_uid (used on Account Deletion)."""
    if not db:
        raise Exception("Firestore client not initialized")

    deleted_ids = set()
    for field in ("owner_id", "creator_id"):
        docs = db.collection(COLLECTION_NAME).where(field, "==", caller_uid).stream()
        for doc in docs:
            if doc.id not in deleted_ids:
                doc.reference.delete()
                deleted_ids.add(doc.id)
    return len(deleted_ids)


def record_ar_telemetry_log(payload: dict, caller_uid: Optional[str] = None) -> str:
    """Stores a sanitized client AR/voice diagnostic event in Firestore `ar_logs`."""
    if not db:
        raise Exception("Firestore client not initialized")
    doc_ref = db.collection(AR_LOGS_COLLECTION).document()
    entry = {
        "id": doc_ref.id,
        "uid": caller_uid or "anonymous",
        "platform": payload.get("platform", "unknown"),
        "os_version": payload.get("os_version"),
        "app_build": payload.get("app_build"),
        "stage": payload.get("stage", "unknown"),
        "code": payload.get("code", "UNKNOWN"),
        "message": (payload.get("message") or "")[:500],
        "recoverable": bool(payload.get("recoverable", True)),
        "lat_bucket": round(float(payload["lat_bucket"]), 3) if payload.get("lat_bucket") is not None else None,
        "lng_bucket": round(float(payload["lng_bucket"]), 3) if payload.get("lng_bucket") is not None else None,
        "created_at": datetime.now(timezone.utc),
    }
    doc_ref.set(entry)
    return doc_ref.id


def is_user_admin(uid: str) -> bool:
    if not db or not uid:
        return False
    snap = db.collection(USERS_COLLECTION).document(uid).get()
    if not snap.exists:
        return False
    return (snap.to_dict() or {}).get("role") == "admin"


def get_admin_overview() -> dict:
    """Returns users, flagged posts, and recent AR telemetry logs for verified admins."""
    if not db:
        raise Exception("Firestore client not initialized")

    users_out = []
    for doc in db.collection(USERS_COLLECTION).limit(100).stream():
        d = doc.to_dict() or {}
        created = _ensure_utc(d.get("createdAt"))
        users_out.append({
            "uid": doc.id,
            "email": d.get("email") or "",
            "display_name": d.get("displayName") or "",
            "role": d.get("role") or "user",
            "tier": d.get("tier") or "free",
            "created_at": created.isoformat() if created else None,
        })

    flagged_out = []
    for doc in db.collection(COLLECTION_NAME).where(filter=FieldFilter("is_flagged", "==", True)).limit(50).stream():
        d = doc.to_dict() or {}
        created = _ensure_utc(d.get("created_at"))
        flagged_out.append({
            "id": doc.id,
            "caption": d.get("caption") or d.get("message_content") or "",
            "place_name": d.get("place_name") or "",
            "owner_id": d.get("owner_id") or d.get("creator_id") or "",
            "created_at": created.isoformat() if created else None,
        })

    logs_out = []
    try:
        for doc in (
            db.collection(AR_LOGS_COLLECTION)
            .order_by("created_at", direction=firestore.Query.DESCENDING)
            .limit(30)
            .stream()
        ):
            d = doc.to_dict() or {}
            created = _ensure_utc(d.get("created_at"))
            logs_out.append({
                "id": doc.id,
                "platform": d.get("platform") or "unknown",
                "app_build": d.get("app_build") or "",
                "stage": d.get("stage") or "",
                "code": d.get("code") or "",
                "message": d.get("message") or "",
                "recoverable": bool(d.get("recoverable", True)),
                "created_at": created.isoformat() if created else None,
            })
    except Exception as e:
        print(f"AR logs query warning: {e}")

    return {
        "users": users_out,
        "flagged_posts": flagged_out,
        "ar_logs": logs_out,
    }


def admin_unflag_post(post_id: str) -> bool:
    if not db:
        return False
    ref = db.collection(COLLECTION_NAME).document(post_id)
    if not ref.get().exists:
        return False
    ref.update({"is_flagged": False})
    return True


def admin_delete_post(post_id: str) -> bool:
    if not db:
        return False
    ref = db.collection(COLLECTION_NAME).document(post_id)
    if not ref.get().exists:
        return False
    ref.delete()
    return True
