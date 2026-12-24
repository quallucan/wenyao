import asyncio
import math
import random
from dataclasses import dataclass
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime

from app.api.schemas.common import Warning
from app.core.clock import SystemClock
from app.core.errors import AppError, ErrorDetails, QuotaScope, WarningCode
from app.core.errors import ErrorCode as E
from app.core.types import MAX_SAFE


def _date(value):
    if not value:
        return None
    try:
        time = parsedate_to_datetime(value)
        return time.astimezone(UTC) if time.tzinfo else None
    except (TypeError, ValueError, OverflowError):
        return None


def retry_after(headers, now):
    value = headers.get("retry-after", headers.get("Retry-After", "")).strip()
    if value.isascii() and value.isdecimal() and len(value) <= 16:
        return min(MAX_SAFE, int(value) * 1000)
    until = _date(value)
    if until:
        return max(
            0,
            math.ceil(
                (until - (_date(headers.get("date", headers.get("Date"))) or now)).total_seconds()
                * 1000
            ),
        )
    return None


SCOPES = {
    "weekly_quota_exhausted": QuotaScope.weekly,
    "weekly_limit_exceeded": QuotaScope.weekly,
    "weekly_quota_exceeded": QuotaScope.weekly,
    "billing_hard_limit_reached": QuotaScope.billing,
    "billing_limit_exceeded": QuotaScope.billing,
    "insufficient_balance": QuotaScope.billing,
    "credit_balance_too_low": QuotaScope.billing,
    "account_quota_exhausted": QuotaScope.account,
    "account_limit_reached": QuotaScope.account,
    "account_quota_exceeded": QuotaScope.account,
    "billing_quota_exhausted": QuotaScope.billing,
    "weekly_quota": QuotaScope.weekly,
    "weekly_limit_reached": QuotaScope.weekly,
    "insufficient_quota": QuotaScope.unknown,
    "quota_exhausted": QuotaScope.unknown,
}


def upstream_error(status, body, headers, uid, clock):
    """Only machine-readable evidence, never upstream prose, enters the decision or error."""
    error = body.get("error", body) if isinstance(body, dict) else {}
    if not isinstance(error, dict):
        error = {}
    tags = [str(error.get(k, "")).lower() for k in ("code", "type", "status", "reason")]
    if isinstance(error.get("details"), list):
        tags.extend(
            str(d.get("reason", "")).lower() for d in error["details"] if isinstance(d, dict)
        )
    details = ErrorDetails(provider_id=uid, upstream_status=status)
    now = clock.now()
    delay = retry_after(headers, now)
    scopes = [SCOPES[t] for t in tags if t in SCOPES]
    scope = next(
        (s for s in scopes if s != QuotaScope.unknown), QuotaScope.unknown if scopes else None
    )
    explicit = error.get("quota_scope")
    if explicit in ("weekly", "billing", "account"):
        scope = QuotaScope(explicit)
    if status == 402 or error.get("billing_required") is True:
        scope = QuotaScope.billing
    if scope:
        reset = error.get("reset_at")
        if isinstance(reset, str):
            try:
                when = datetime.fromisoformat(reset)
                if when.tzinfo:
                    delay = max(delay or 0, math.ceil((when - now).total_seconds() * 1000))
            except ValueError:
                pass
        return AppError(
            E.E_LLM_QUOTA_EXHAUSTED, details=details, quota_scope=scope, retry_after_ms=delay
        )
    if status == 429 or set(tags) & {
        "429",
        "rate_limit_error",
        "rate_limit_exceeded",
        "resource_exhausted",
        "rate_limit",
        "too_many_requests",
    }:
        return AppError(E.E_LLM_RATE_LIMITED, details=details, retry_after_ms=delay)
    if status in (401, 403) or set(tags) & {
        "authentication_error",
        "permission_error",
        "invalid_api_key",
        "unauthenticated",
    }:
        code = E.E_AUTH_API_KEY_INVALID
    elif set(tags) & {"context_length_exceeded", "context_window_exceeded", "prompt_too_long"}:
        code = E.E_LLM_CONTEXT_OVERFLOW
    elif set(tags) & {"content_policy_violation", "content_filter", "safety"}:
        code = E.E_LLM_CONTENT_FILTERED
    elif (
        status >= 500
        or set(tags) & {"overloaded_error", "server_error"}
        or (status < 400 and "api_error" in tags)
    ):
        return AppError(E.E_LLM_UPSTREAM_5XX, details=details, retry_after_ms=delay)
    elif status >= 400:
        code = E.E_LLM_REQUEST_REJECTED
    else:
        code = E.E_LLM_PROTOCOL_ERROR
    return AppError(code, details=details)


@dataclass
class Bucket:
    updated: float
    tokens: float = 5
    resume: float = 0

    def acquire(self, now):
        self.tokens = min(5, self.tokens + max(0, now - self.updated) * 2)
        self.updated = now
        wait = max(self.resume - now, (1 - self.tokens) / 2)
        if wait <= 0:
            self.tokens -= 1
            return 0
        return min(MAX_SAFE, max(1, math.ceil(wait * 1000)))


class Limits:
    def __init__(self, clock=None, sleep=asyncio.sleep, jitter=None):
        self.clock = clock or SystemClock()
        self.sleep = sleep
        self.jitter = jitter or (lambda: random.randint(0, 250))
        self.buckets = {}

    async def execute(self, key, settings, attempt, *, notify=None, published=None, fallback=None):
        """Cancellation propagates through both sleeps and the active response context."""
        bucket = self.buckets.setdefault(key, Bucket(self.clock.monotonic()))
        retries = 0
        while True:
            while delay := bucket.acquire(self.clock.monotonic()):
                if not settings.auto_wait and bucket.resume > self.clock.monotonic():
                    raise AppError(E.E_LLM_RATE_LIMITED, retry_after_ms=delay)
                if notify:
                    await notify(
                        Warning(
                            code=WarningCode.RATE_LIMIT_WAIT,
                            message=f"请求限流，将等待 {delay} 毫秒",
                            retry_after_ms=delay,
                        )
                    )
                await self.sleep(delay / 1000)
            try:
                return await attempt()
            except AppError as exc:
                if exc.code == E.E_LLM_QUOTA_EXHAUSTED and fallback:
                    exc.details = ErrorDetails(
                        **exc.details.model_dump(),
                        fallback_provider_id=fallback.provider_id,
                        fallback_model_id=fallback.model_id,
                    )
                if exc.code != E.E_LLM_RATE_LIMITED:
                    raise
                delay = max(exc.retry_after_ms or 0, min(60000, 1000 * 2**retries) + self.jitter())
                bucket.resume = max(bucket.resume, self.clock.monotonic() + delay / 1000)
                if (
                    not settings.auto_wait
                    or retries >= settings.max_retries
                    or (published and published())
                ):
                    exc.retry_after_ms = delay
                    raise
                retries += 1
