from pydantic import BaseModel, Field
from typing import Optional, Literal
from datetime import datetime, timedelta, timezone

PERMANENT_EXPIRES_AT = datetime(2099, 12, 31, 0, 0, 0, tzinfo=timezone.utc)


def _default_expires_at() -> datetime:
    return datetime.now(timezone.utc) + timedelta(hours=24)


class PostCreate(BaseModel):
    client_post_id: Optional[str] = Field(default=None, max_length=64)
    latitude: float
    longitude: float
    altitude: float
    post_type: str = "pin"
    caption: str
    creator_id: str
    owner_id: Optional[str] = None
    visibility_type: Literal["1-to-1", "1-to-many"]
    reach: int = Field(default=0, description="The intended reach distance or amount")
    place_name: Optional[str] = None
    place_category: Optional[str] = None
    expires_at: Optional[datetime] = Field(default_factory=_default_expires_at)
    is_permanent: bool = False
    anchor_surface: Optional[str] = None
    action_url: Optional[str] = None
    is_flagged: bool = False


class PostUpdate(BaseModel):
    caption: Optional[str] = None
    is_permanent: Optional[bool] = None
    expires_at: Optional[datetime] = None
    action_url: Optional[str] = None
    post_type: Optional[Literal["pin", "balloon"]] = None
    altitude: Optional[float] = None
    claim_from_uid: Optional[str] = None


class PostResponse(PostCreate):
    id: str
    created_at: datetime
    unique_views: int = 0
    cta_text: Optional[str] = None
    cta_action: Optional[str] = None
    is_safe: bool = True
    expires_at: Optional[datetime] = None
    is_permanent: bool = False
    is_flagged: bool = False


class VoiceParseRequest(BaseModel):
    transcript: str = Field(..., min_length=1, max_length=600)
    place_name: Optional[str] = None
    place_category: Optional[str] = None
    default_surface: Optional[str] = None
    is_signed_in: bool = False


class VoiceParseResponse(BaseModel):
    clean_caption: str
    post_type: Optional[Literal["pin", "balloon"]] = None
    is_permanent: Optional[bool] = None
    cta_text: Optional[str] = None
    cta_action: str = "none"
    is_safe: bool = True


class ArTelemetryLogRequest(BaseModel):
    platform: str = Field(default="unknown", max_length=32)
    os_version: Optional[str] = Field(default=None, max_length=64)
    app_build: Optional[str] = Field(default=None, max_length=32)
    stage: str = Field(..., max_length=64)
    code: str = Field(..., max_length=64)
    message: str = Field(..., max_length=500)
    recoverable: bool = True
    lat_bucket: Optional[float] = None
    lng_bucket: Optional[float] = None


class PublicPostPreview(BaseModel):
    id: str
    caption: str
    place_name: Optional[str] = None
    place_category: Optional[str] = None
    post_type: str = "pin"
    anchor_surface: Optional[str] = None
    is_permanent: bool = False
    hours_remaining: Optional[int] = None
    approx_distance_m: Optional[int] = None
    cta_text: Optional[str] = None
