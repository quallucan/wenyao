"""B2/B3 routes are intentionally not installed yet. Their DTOs must already interoperate."""

import json
from uuid import uuid4

import pytest
from conftest import ROOT
from pydantic import ValidationError

from app.api.schemas import common as c
from app.api.schemas import documents as d
from app.api.schemas import preferences as p
from app.api.sse import EVENTS
from app.core.errors import AppError, ErrorCode, ErrorDetails


def test_remaining_samples(samples):
    inputs = {
        5: c.Word,
        6: c.Text,
        11: d.Start,
        14: d.Resume,
        16: d.Retry,
        17: d.Export,
        23: p.Test,
    }
    outputs = {
        5: c.Done,
        6: c.Done,
        7: c.Accepted,
        8: d.Overview,
        9: c.Page[d.Summary],
        10: d.Detail,
        11: d.Control,
        13: d.Control,
        14: d.Control,
        15: d.Control,
        16: d.Control,
        23: p.Diagnostic,
        24: p.Models,
    }
    for cases, key in ((inputs, "body"), (outputs, "response")):
        for number, model in cases.items():
            sample = samples[number][key]
            dto = model.model_validate(sample)
            assert dto.model_dump(mode="json", exclude_unset=True) == sample
            with pytest.raises(ValidationError):
                model.model_validate({**sample, "unknown": True})
    assert d.StreamQuery.model_validate(samples[12]["query"]).run_id
    assert d.LocalFile(local_path="C:/Papers/a.txt").local_path


def test_event_samples():
    section = (
        (ROOT / "docs/design/02-backend-design.md")
        .read_text(encoding="utf8")
        .split("### 3.7")[1]
        .split("### 3.8")[0]
    )
    frames = section.split("event: ")[1:]
    assert len(frames) == 6
    for frame in frames:
        name, line = frame.splitlines()[:2]
        data = json.loads(line.removeprefix("data: "))
        assert EVENTS[name].model_validate(data).model_dump(mode="json") == data
    with pytest.raises(ValidationError):
        ErrorDetails.model_validate({"input": "not accepted"})
    with pytest.raises(ValidationError):
        ErrorDetails.model_validate({"line": None})
    assert (
        c.Error.from_exception(AppError(ErrorCode.E_LLM_RATE_LIMITED), str(uuid4())).quota_scope
        == "window"
    )


def test_strict_payloads():
    uid = str(uuid4())
    assert c.Word(query="spin", target_language="arbitrary non-catalog language").stream
    for value in [
        {"query": "x\ny"},
        {"query": "x", "provider_id": uid},
        {"query": "x", "stream": 0},
        {"query": "x", "glossary_ids": [uid, uid]},
    ]:
        with pytest.raises(ValidationError):
            c.Word.model_validate(value)
    with pytest.raises(AppError):
        c.Text(query="  ")
    with pytest.raises(ValidationError):
        d.Export(format="pdf", include_frontmatter=True)
    with pytest.raises(ValidationError):
        d.Export(format="markdown", style={})
    with pytest.raises(ValidationError):
        p.Settings(confidence_threshold=float("inf"))


async def test_provider_lease(app, samples):
    container = app.state.container
    await container.start()
    try:
        service = container.preferences
        provider = await service.write_provider(p.ProviderWrite(**samples[20]["body"]))
        uid = provider.provider_id
        async with service.lease_provider(uid) as (snapshot, proxy, credentials):
            assert (
                snapshot.provider_id == uid and proxy.mode == "direct" and not credentials.api_key
            )
            async with service.lease_provider(uid):
                assert service.leases[uid] == 2
            with pytest.raises(AppError) as err:
                await service.delete_provider(uid)
            assert err.value.status == 409
        await service.delete_provider(uid)
    finally:
        await container.close()
