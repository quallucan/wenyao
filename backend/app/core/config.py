import re
from dataclasses import dataclass, field
from typing import Literal


@dataclass(frozen=True, slots=True)
class Config:
    mode: Literal["sidecar", "remote"] = "sidecar"
    host: str = "127.0.0.1"
    port: int = 0
    parent_pid: int | None = None
    token: str | None = field(default=None, repr=False)
    remote_bearer: str | None = field(default=None, repr=False)
    app_version: str = "0.1.0-alpha2"
    api_version: str = "v1"
    max_upload_bytes: int = 104857600
    max_body_bytes: int = 8 * 1024 * 1024

    def __post_init__(self):
        if self.mode == "sidecar":
            if (
                self.host != "127.0.0.1"
                or self.remote_bearer
                or (self.token is not None and not re.fullmatch("[a-f0-9]{64}", self.token))
            ):
                raise ValueError("invalid sidecar configuration")
        elif (
            self.mode != "remote"
            or self.token
            or self.parent_pid
            or not re.fullmatch(r"[A-Za-z0-9._~+/-]+=*", self.remote_bearer or "")
        ):
            raise ValueError("invalid remote configuration")
