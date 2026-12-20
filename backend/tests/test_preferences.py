import sqlite3
from uuid import uuid4

from conftest import BASE

from app.core.errors import AppError, ErrorCode
from app.platform.secrets import mask_last4

P = BASE + "/providers"
S = BASE + "/settings"
G = BASE + "/glossaries"
H = BASE + "/history"


def test_provider_samples(client, samples):
    r = client.post(P, json=samples[20]["body"])
    assert r.status_code == 201
    uid = r.json()["provider_id"]
    assert r.json() == dict(samples[20]["response"], provider_id=uid)
    assert client.get(P).json() == [dict(samples[19]["response"][0], provider_id=uid)]
    url = P + "/" + uid
    assert client.put(url, json=samples[21]["body"]).json() == dict(
        samples[21]["response"], provider_id=uid
    )
    assert client.post(P, json=samples[20]["body"]).status_code == 409
    r = client.delete(url)
    assert r.status_code == 204 and not r.content
    assert client.delete(url).status_code == 404


def test_secrets(client, samples, paths):
    body = samples[20]["body"]
    secret = "dummy-private-value"
    hidden = "custom-sentinel"
    store = client.app.state.container.secrets
    r = client.post(P, json=dict(body, api_key=secret, headers={"X-Lab": hidden}))
    assert r.status_code == 201 and secret not in r.text and hidden not in r.text
    assert r.json()["key_last4"] == secret[-4:] and r.json()["header_names"] == ["X-Lab"]
    uri = P + "/" + r.json()["provider_id"]
    assert client.put(uri, json=body).json() == r.json()
    for change in [
        {"adapter_type": "gemini"},
        {"base_url": body["base_url"] + "/new"},
        {"base_url": "http://localhost:5000"},
    ]:
        assert client.put(uri, json={**body, **change, "api_key": None}).status_code == 409
        assert client.put(uri, json={**body, **change, "headers": {}}).status_code == 409
    bundle = client.post(S + "/export")
    for item in (secret, hidden, "X-Lab", "credential_ref", "api_key", "header_names", "key_last4"):
        assert item not in bundle.text
    assert client.post(S + "/import", json=bundle.json()).status_code == 200
    changed = bundle.json()
    changed["providers"][0]["adapter_type"] = "gemini"
    assert client.post(S + "/import", json=changed).status_code == 409
    updated = client.put(
        uri, json=dict(body, api_key="abc", headers={}, adapter_type="gemini")
    ).json()
    assert updated["key_last4"] is None and updated["has_api_key"] and not updated["header_names"]
    assert len(store.entries) == 1
    assert not client.put(uri, json=dict(body, api_key=None)).json()["has_api_key"]
    assert not store.entries
    for f in paths.db.parent.glob("app.db*"):
        raw = f.read_bytes()
        assert secret.encode() not in raw and hidden.encode() not in raw
    assert mask_last4("1234") is None and mask_last4("12345") == "2345"


def test_failed_switch(client, samples, monkeypatch):
    body = samples[20]["body"]
    c = client.app.state.container
    r = client.post(P, json=dict(body, api_key="first"))
    original = c.secrets.entries.copy()
    real_get = c.secrets.get

    async def fail_readback(ref):
        return await real_get(ref) if ref in original else None

    monkeypatch.setattr(c.secrets, "get", fail_readback)
    url = P + "/" + r.json()["provider_id"]
    assert client.put(url, json=dict(body, api_key="next")).status_code == 503
    assert c.secrets.entries == original and client.get(P).json() == [r.json()]

    async def fail_delete(ref):
        raise AppError(ErrorCode.E_AUTH_STORE_UNAVAILABLE)

    monkeypatch.setattr(c.secrets, "delete", fail_delete)
    assert client.delete(url).status_code == 204
    with sqlite3.connect(c.paths.db) as db:
        assert db.execute("SELECT credential_ref FROM credential_cleanup").fetchone() == (
            next(iter(original)),
        )


def test_negative_provider(client, samples):
    body = samples[20]["body"]
    model = body["models"][0]
    for key in (
        "host",
        "Authorization",
        "COOKIE",
        "proxy-authorization",
        "content-length",
        "Transfer-Encoding",
        "x-api-key",
        "x-goog-api-key",
        "x bad",
        "X\n",
    ):
        assert client.post(P, json=dict(body, headers={key: "v"})).status_code == 422
    for change in [
        {"api_key": ""},
        {"api_key": 1},
        {"api_key": "x" * 4097},
        {"api_key": "x\ry"},
        {"headers": None},
        {"headers": {"X": "x\ny"}},
        {"headers": {"X": ""}},
        {"headers": {"X": "1", "x": "2"}},
        {"headers": {f"x{k}": "v" for k in range(17)}},
        {"models": [model, model]},
        {"models": [dict(model, model_id=str(i)) for i in range(257)]},
        {"models": [dict(model, max_tokens=model["context_window"])]},
        {"is_local": 1},
        {"proxy": {"mode": "system"}},
        {"proxy": {"url": "http://localhost:1234"}},
        {"proxy": {"mode": "manual"}},
        {"base_url": "https://example.org"},
    ]:
        assert client.post(P, json={**body, **change}).status_code == 422, change.keys()
    for url in [
        "http://example.org",
        "https://169.254.169.254",
        "https://[::1]",
        "https://10.0.0.1",
        "https://mixed.example",
        "https://host/../secret",
        "https://host/%2e",
        "https://user@host",
        "https://host?a=1",
        "https://host#x",
        "https://127.1",
        "https://host:99999",
        "https://foo\\bar",
    ]:
        assert client.post(P, json=dict(body, is_local=False, base_url=url)).status_code == 422, url
    cloud = dict(body, is_local=False, base_url="https://public.example/v1")
    assert (
        client.post(
            P, json=dict(cloud, proxy={"mode": "manual", "url": "http://user:pass@localhost:1234"})
        ).status_code
        == 422
    )
    good = client.post(
        P,
        json=dict(cloud, api_key="key", proxy={"mode": "manual", "url": "socks5://127.0.0.1:1080"}),
    )
    assert good.status_code == 201
    assert client.put(P + "/" + good.json()["provider_id"], json=cloud).status_code == 409


def test_settings(client, samples):
    # DESIGN-02 samples predate the additive parser settings. Keep the original
    # import and patch inputs unchanged to exercise backward compatibility.
    for n in (25, 26, 27, 28):
        expected = samples[n]["response"]
        settings = expected["settings"] if n == 27 else expected
        settings.update(pdf_parser="local_text")
        settings["routes"].update(vlm=None, ocr=None)
    assert client.get(S).json() == samples[25]["response"]
    assert client.post(S + "/export").json() == samples[27]["response"]
    assert client.patch(S, json=samples[26]["body"]).json() == samples[26]["response"]
    assert client.post(S + "/import", json=samples[28]["body"]).json() == samples[28]["response"]
    assert client.patch(S, json={"ui": {"theme": "dark"}}).json()["ui"] == dict(
        samples[25]["response"]["ui"], theme="dark"
    )
    for patch in [
        {},
        {"strictness": None},
        {"ui": None},
        {"ui": {"theme": None}},
        {"proxy": {"mode": "manual"}},
        {"routes": {"text": {"model_id": "absent"}}},
        {"detector_provider": "external"},
        {"chunk_tokens": False},
        {"ui": {"unknown": True}},
        {"extra": True},
    ]:
        assert client.patch(S, json=patch).status_code == 422, patch
    body = samples[20]["body"]
    uid = client.post(P, json=body).json()["provider_id"]
    route = {"provider_id": uid, "model_id": "lab-7b"}
    assert client.patch(S, json={"routes": {"word": route}}).status_code == 200
    assert (
        client.patch(S, json={"routes": {"word": {"model_id": "lab-7b"}}}).json()["routes"]["word"]
        == route
    )
    assert client.patch(S, json={"routes": {"word": {"model_id": "missing"}}}).status_code == 422
    assert client.put(P + "/" + uid, json=dict(body, models=[])).status_code == 409
    assert client.delete(P + "/" + uid).status_code == 409
    assert client.patch(S, json={"routes": {"word": None}}).status_code == 200
    assert client.delete(P + "/" + uid).status_code == 204
    assert client.patch(S, json={"custom_prompt": "Bearer private-marker"}).status_code == 200
    assert client.post(S + "/export").status_code == 422


def test_atomic_import(client, samples):
    uid = str(uuid4())
    provider = dict(samples[20]["body"], provider_id=uid)
    for version in (2, True, "1", 1.0):
        assert (
            client.post(
                S + "/import", json={"schema_version": version, "settings": {}, "providers": []}
            ).status_code
            == 422
        )
    bundle = {"schema_version": 1, "settings": {"history_days": 0}, "providers": [provider]}
    assert (
        client.post(
            S + "/import", json=dict(bundle, providers=[dict(provider, api_key="x")])
        ).status_code
        == 422
    )
    assert (
        client.post(
            S + "/import",
            json=dict(bundle, providers=[provider, dict(provider, provider_id=str(uuid4()))]),
        ).status_code
        == 409
    )
    assert client.get(P).json() == [] and client.get(S).json()["history_days"] == 90
    assert client.post(S + "/import", json=bundle).json()["history_days"] == 0
    assert client.post(S + "/import", json=dict(bundle, providers=[])).status_code == 200
    assert client.get(P).json()[0]["provider_id"] == uid


def test_glossary_json_and_csv(client, samples):
    r = client.post(G, json=samples[30]["body"])
    assert r.status_code == 201
    uid = r.json()["glossary_id"]
    url = G + "?glossary_id=" + uid
    assert r.json() == dict(samples[30]["response"], glossary_id=uid)
    assert client.get(url).json() == [dict(samples[29]["response"][0], glossary_id=uid)]
    assert client.put(url, json=samples[31]["body"]).json() == dict(
        samples[31]["response"], glossary_id=uid
    )
    assert client.post(G, json=samples[30]["body"]).status_code == 409
    assert client.put(G, json=samples[30]["body"]).status_code == 422

    def csv_call(rows, name="terms", method="POST", uri=G):
        data = ("\ufeffsource,target,note\r\n" + rows).encode()
        return client.request(
            method, uri, data={"name": name}, files={"file": ("terms.csv", data, "text/csv")}
        )

    accepted = csv_call(' Spin , 自旋 ,"x,y"\r\nspin,旋转,"a\r\nb"')
    assert accepted.status_code == 201 and accepted.json()["terms"][0] == {
        "source": "Spin",
        "target": "自旋",
        "note": "x,y",
    }
    for rows, line in [
        ("e\u0301,x,\né,y,", 3),
        ("ok,x,\n ,y,", 3),
        ('"oops', 2),
        ("x,y", 2),
        ("a,b,\nc, ,", 3),
    ]:
        bad = csv_call(rows, "other", "PUT", url)
        assert bad.status_code == 422 and bad.json()["details"]["line"] == line
        assert client.get(url).json() == [r.json()]
    assert csv_call("x,y,", "other", "PUT", url).json()["terms"][0]["target"] == "y"
    assert client.delete(url).status_code == 204 and client.get(url).status_code == 404
    dup = {"name": "dupe", "terms": [{"source": "a", "target": "b"}] * 2}
    assert client.post(G, json=dup).json()["details"]["line"] == 2
    assert csv_call("".join(f"{i},a,\n" for i in range(10001))).json()["details"]["line"] == 10002


def test_history(client, samples, paths):
    row = samples[34]["response"]
    uid = row["history_id"]
    client.post(
        S + "/import",
        json={
            "schema_version": 1,
            "settings": {},
            "providers": [dict(samples[20]["body"], provider_id=row["provider_id"])],
        },
    )
    with sqlite3.connect(paths.db) as db:
        for i in range(3):
            db.execute(
                "INSERT INTO translation_history VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                (
                    uid if i == 0 else str(uuid4()),
                    str(uuid4()),
                    "text" if i == 0 else "word",
                    row["source_text"] if not i else "abc",
                    "中文",
                    "英语",
                    row["result_text"] if not i else ("%_!" if i == 1 else "word"),
                    row["provider_id"],
                    "lab-7b",
                    204,
                    0,
                    row["created_at"],
                ),
            )
    assert client.get(H, params=samples[33]["query"]).json() == samples[33]["response"]
    assert client.get(H, params={"q": "%_!"}).json()["total"] == 1
    assert client.get(H, params={"created_before": row["created_at"]}).json()["total"] == 0
    page = client.get(H, params={"created_from": row["created_at"], "limit": 1, "offset": 1}).json()
    assert page["total"] == 3 and len(page["items"]) == 1
    ids = [i["history_id"] for i in client.get(H).json()["items"]]
    assert ids == sorted(ids, reverse=True)
    for params in ({"is_pinned": "1"}, {"limit": 0}, {"unknown": 1}, {"created_before": "bad"}):
        assert client.get(H, params=params).status_code == 422
    url = H + "/" + uid
    assert client.get(url).json() == row
    assert client.patch(url, json={"is_pinned": 1}).status_code == 422
    assert client.patch(url, json=samples[35]["body"]).json() == samples[35]["response"]
    assert client.delete(H).status_code == 422
    assert client.delete(H, params=samples[37]["query"]).json() == {"deleted": 2}
    assert client.delete(url).status_code == 204 and client.get(url).status_code == 404
    assert client.delete(H, params={"confirm_all": "true"}).json() == {"deleted": 0}
