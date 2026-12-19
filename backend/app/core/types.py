from datetime import datetime
from typing import Annotated

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, StringConstraints

UUID_PATTERN = r"[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}"
MAX_SAFE = 9007199254740991
U = Annotated[str, Field(pattern=f"^{UUID_PATTERN}$", json_schema_extra={"format": "uuid"})]
N = Annotated[int, Field(ge=0, le=MAX_SAFE)]
Name = Annotated[
    str,
    StringConstraints(strip_whitespace=True, min_length=1, max_length=128, pattern=r"^[^\p{Cc}]+$"),
]
NonEmpty = Annotated[str, Field(min_length=1)]


def valid_time(value: str) -> str:
    datetime.fromisoformat(value)
    return value


Time = Annotated[
    str,
    Field(pattern=r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$"),
    AfterValidator(valid_time),
]


class DTO(BaseModel):
    model_config = ConfigDict(
        extra="forbid", strict=True, allow_inf_nan=False, hide_input_in_errors=True, frozen=True
    )
