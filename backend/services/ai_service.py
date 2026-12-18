import os
import json
import re
from typing import Optional
from google import genai
from google.genai import types

PROJECT_ID = os.environ.get("GOOGLE_CLOUD_PROJECT", "dbomar-post-mvp")
PRIMARY_LOCATION = "global"
PRIMARY_MODEL_ID = "gemini-4-hydrogen"
FALLBACK_LOCATION = "us-central1"
FALLBACK_MODEL_ID = "gemini-2.5-flash"

try:
    primary_client = genai.Client(
        vertexai=True,
        project=PROJECT_ID,
        location=PRIMARY_LOCATION,
        http_options=types.HttpOptions(timeout=4200),
    )
except Exception as e:
    print(f"Failed to initialize primary Gemini 4 Hydrogen client: {e}")
    primary_client = None

try:
    fallback_client = genai.Client(
        vertexai=True,
        project=PROJECT_ID,
        location=FALLBACK_LOCATION,
        http_options=types.HttpOptions(timeout=3000),
    )
except Exception as e:
    print(f"Failed to initialize fallback Gemini 2.5 Flash client: {e}")
    fallback_client = None

_MODERATION_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "is_safe": {"type": "BOOLEAN"},
        "cta_text": {"type": "STRING", "nullable": True},
        "cta_action": {
            "type": "STRING",
            "enum": ["phone", "url", "directions", "none"],
        },
    },
    "required": ["is_safe", "cta_action"],
}

_VOICE_PARSE_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "clean_caption": {"type": "STRING"},
        "post_type": {
            "type": "STRING",
            "enum": ["pin", "balloon"],
            "nullable": True,
        },
        "is_permanent": {"type": "BOOLEAN", "nullable": True},
        "is_safe": {"type": "BOOLEAN"},
        "cta_text": {"type": "STRING", "nullable": True},
        "cta_action": {
            "type": "STRING",
            "enum": ["phone", "url", "directions", "none"],
        },
    },
    "required": ["clean_caption", "is_safe", "cta_action"],
}

_SAFETY_SETTINGS = [
    types.SafetySetting(
        category=types.HarmCategory.HARM_CATEGORY_HATE_SPEECH,
        threshold=types.HarmBlockThreshold.BLOCK_ONLY_HIGH,
    ),
    types.SafetySetting(
        category=types.HarmCategory.HARM_CATEGORY_DANGEROUS_CONTENT,
        threshold=types.HarmBlockThreshold.BLOCK_ONLY_HIGH,
    ),
    types.SafetySetting(
        category=types.HarmCategory.HARM_CATEGORY_SEXUALLY_EXPLICIT,
        threshold=types.HarmBlockThreshold.BLOCK_ONLY_HIGH,
    ),
    types.SafetySetting(
        category=types.HarmCategory.HARM_CATEGORY_HARASSMENT,
        threshold=types.HarmBlockThreshold.BLOCK_ONLY_HIGH,
    ),
]

_FILLER_PREFIX_RE = re.compile(
    r"^(?:(?:um+|uh+|hey\s+post|okay\s+post|ok\s+post|post\s+this|please)[,\s]+)*"
    r"(?:(?:put|drop|stick|leave|add|make|create|post)\s+"
    r"(?:a\s+|an\s+)?"
    r"(?:permanent\s+|forever\s+|today\s+|24[- ]hour\s+)?"
    r"(?:building\s+sticker|sticker|sky\s+balloon|balloon|ground\s+pin|pin|note|post|message)"
    r"(?:\s+(?:here|on\s+this\s+(?:wall|building|spot)))?"
    r"(?:\s+(?:forever|permanently|for\s+today|just\s+for\s+today|today))?"
    r"(?:\s+(?:saying|that\s+says|that|to\s+say))?\s*[,:]?\s*)",
    re.IGNORECASE,
)

_TRAILING_META_RE = re.compile(
    r"[,.]?\s*(?:make\s+it\s+(?:a\s+)?(?:sky\s+balloon|balloon|building\s+sticker|sticker)|"
    r"pin\s+it\s+forever|keep\s+it\s+forever|just\s+for\s+today|for\s+today\s+only)\s*$",
    re.IGNORECASE,
)


def _strip_code_fences(raw_text: str) -> str:
    cleaned = (raw_text or "").strip()
    if cleaned.startswith("```json"):
        cleaned = cleaned[7:]
    elif cleaned.startswith("```"):
        cleaned = cleaned[3:]
    if cleaned.endswith("```"):
        cleaned = cleaned[:-3]
    return cleaned.strip()


def _parse_moderation_json(raw_text: str) -> dict:
    result = json.loads(_strip_code_fences(raw_text))
    action = result.get("cta_action", "none")
    if action not in ("phone", "url", "directions", "none"):
        action = "none"
    return {
        "is_safe": bool(result.get("is_safe", True)),
        "cta_text": result.get("cta_text"),
        "cta_action": action,
    }


def heuristic_parse_voice_intent(transcript: str) -> dict:
    """Deterministic zero-latency natural-language fallback parser."""
    raw = re.sub(r"\s+", " ", (transcript or "").strip())
    lower = raw.lower()

    post_type = None
    if any(k in lower for k in ("sky balloon", "balloon", "parked", "tailgate")):
        post_type = "balloon"
    elif any(k in lower for k in ("building sticker", "sticker", "on this wall", "on the wall")):
        post_type = "pin"

    is_permanent = None
    if any(k in lower for k in ("for today", "just today", "today only", "24 hours", "tonight", "parked", "tailgate")):
        is_permanent = False
    elif any(k in lower for k in ("forever", "permanent", "permanently")):
        is_permanent = True

    cleaned = _FILLER_PREFIX_RE.sub("", raw).strip()
    cleaned = _TRAILING_META_RE.sub("", cleaned).strip(" ,.-:")
    if not cleaned:
        cleaned = raw
    if len(cleaned) > 52:
        cut = cleaned[:52].rsplit(" ", 1)[0]
        cleaned = cut if len(cut) >= 24 else cleaned[:52].strip()

    return {
        "clean_caption": cleaned or "Great spot",
        "post_type": post_type,
        "is_permanent": is_permanent,
        "is_safe": True,
        "cta_text": "Walk Here",
        "cta_action": "directions",
    }


def parse_voice_post_intent(
    transcript: str,
    place_name: Optional[str] = None,
    place_category: Optional[str] = None,
    default_surface: Optional[str] = None,
    is_signed_in: bool = False,
) -> dict:
    """
    Distills natural spoken dictation (from phone mic, smartglasses, or watch)
    into crisp <=52-char 2-line sticker copy plus inferred post_type and lifespan.
    """
    fallback = heuristic_parse_voice_intent(transcript)
    if not primary_client and not fallback_client:
        return fallback

    context_parts = []
    if place_name or place_category:
        context_parts.append(f"Location: {place_name or 'Unknown'} ({place_category or 'Unknown'}).")
    if default_surface:
        context_parts.append(f"Aimed surface: {default_surface}.")
    context_parts.append(f"User signed in: {is_signed_in}.")
    context_str = " ".join(context_parts)

    prompt = (
        f"Convert this spoken AR voice note into structured JSON. {context_str}\n"
        "Rules:\n"
        '1. "clean_caption": Strip command wrappers like "put a sticker here saying" or "um", '
        "keep the speaker's authentic tone, max 52 characters so it fits a 2-line building sticker cleanly.\n"
        '2. "post_type": "balloon" ONLY if they asked for a balloon or mentioned parking/tailgate/crowd meeting; '
        '"pin" if they asked for a sticker/wall note; null otherwise.\n'
        '3. "is_permanent": false if they said for today/tonight/24h/parked/line wait; '
        "true if they explicitly said forever/permanent; null otherwise.\n"
        '4. "is_safe": false only if hateful, illegal, explicit, or abusive; true otherwise.\n'
        '5. "cta_text": 1-3 word CTA like "Walk Here", "View Menu", "Call Now", or null; '
        '"cta_action": one of "phone", "url", "directions", "none".\n'
        f'Spoken transcript: "{transcript}"'
    )

    for client, model_id, t_cfg in (
        (primary_client, PRIMARY_MODEL_ID, types.ThinkingConfig(thinking_level="LOW")),
        (fallback_client, FALLBACK_MODEL_ID, types.ThinkingConfig(thinking_budget=0)),
    ):
        if not client:
            continue
        try:
            response = client.models.generate_content(
                model=model_id,
                contents=prompt,
                config=types.GenerateContentConfig(
                    response_mime_type="application/json",
                    response_schema=_VOICE_PARSE_SCHEMA,
                    thinking_config=t_cfg,
                    safety_settings=_SAFETY_SETTINGS,
                ),
            )
            parsed = json.loads(_strip_code_fences(response.text))
            caption = (parsed.get("clean_caption") or "").strip()
            if not caption:
                caption = fallback["clean_caption"]
            if len(caption) > 56:
                cut = caption[:52].rsplit(" ", 1)[0]
                caption = cut if len(cut) >= 20 else caption[:52].strip()
            p_type = parsed.get("post_type")
            if p_type not in ("pin", "balloon"):
                p_type = fallback["post_type"]
            action = parsed.get("cta_action", "none")
            if action not in ("phone", "url", "directions", "none"):
                action = "none"
            return {
                "clean_caption": caption,
                "post_type": p_type,
                "is_permanent": parsed.get("is_permanent", fallback["is_permanent"]),
                "is_safe": bool(parsed.get("is_safe", True)),
                "cta_text": parsed.get("cta_text"),
                "cta_action": action,
            }
        except Exception as e:
            print(f"Voice intent parse fallback from {model_id}: {e}")

    return fallback


def analyze_post_content(content: str, place_name: Optional[str] = None, place_category: Optional[str] = None) -> dict:
    """
    Analyzes the post text using Gemini 4 Hydrogen (thinking_level=LOW for ~1.9s latency)
    and falls back automatically to GA Gemini 2.5 Flash (thinking_budget=0) if needed:
    1. Checks for safety flags.
    2. Generates a concise contextual Call to Action (CTA).
    Returns a dict with: is_safe (bool), cta_text (str | None), cta_action (str)
    """
    if not primary_client and not fallback_client:
        return {"is_safe": True, "cta_text": None, "cta_action": None}

    context_str = ""
    if place_name or place_category:
        context_str = (
            f"This AR post was physically pinned to a building/location: "
            f"{place_name or 'Unknown'} (Category: {place_category or 'Unknown'}). "
        )

    prompt = (
        f"Analyze this user-generated AR post. {context_str}\n"
        'Return JSON with: '
        '"is_safe" (false only if hateful, illegal, explicit, or abusive; true otherwise), '
        '"cta_text" (1-3 word button label like "Walk Here", "Get Directions", "Call Now", "View Menu", or null if none fits), '
        '"cta_action" (one of "phone", "url", "directions", "none").\n'
        f'Post content: "{content}"'
    )

    if primary_client:
        try:
            response = primary_client.models.generate_content(
                model=PRIMARY_MODEL_ID,
                contents=prompt,
                config=types.GenerateContentConfig(
                    response_mime_type="application/json",
                    response_schema=_MODERATION_SCHEMA,
                    thinking_config=types.ThinkingConfig(thinking_level="LOW"),
                    safety_settings=_SAFETY_SETTINGS,
                ),
            )
            return _parse_moderation_json(response.text)
        except Exception as e:
            print(f"Primary Gemini 4 Hydrogen failed/timed out, falling back to 2.5 Flash: {e}")

    if fallback_client:
        try:
            response = fallback_client.models.generate_content(
                model=FALLBACK_MODEL_ID,
                contents=prompt,
                config=types.GenerateContentConfig(
                    response_mime_type="application/json",
                    response_schema=_MODERATION_SCHEMA,
                    thinking_config=types.ThinkingConfig(thinking_budget=0),
                    safety_settings=_SAFETY_SETTINGS,
                ),
            )
            return _parse_moderation_json(response.text)
        except Exception as e:
            print(f"Fallback Gemini 2.5 Flash error: {e}")

    # Default to safe with no CTA on AI timeout/error so user post creation never stalls
    return {"is_safe": True, "cta_text": None, "cta_action": "none"}
