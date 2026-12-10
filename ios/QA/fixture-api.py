import json
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlsplit


CREATED = "2026-01-01T10:00:00Z"
COACH = "Тренер QA"
GROUPS = [
    dict(id="qa-foundations", coachId="qa-coach", name="Группа QA", sport="BJJ",
         location="Зал QA", scheduleText="", memberCount=1),
    dict(id="qa-private", coachId="qa-coach", name="Другая группа QA", sport="BJJ",
         location="Зал QA", scheduleText="", memberCount=1),
]
ROLES_BY_EMAIL = {f"{role}@matori-smoke.example": role for role in ("athlete", "coach")}
ATHLETE_GROUPS = {GROUPS[0]["id"]}
DEMO_URL = "https://vkvideo.ru/video-100_200"


def material(identifier, title, category, group_ids):
    return dict(id=identifier, title=title, category=category, groupIds=group_ids,
                url=DEMO_URL, coachId="qa-coach", coachName=COACH, createdAt=CREATED)


MATERIALS = [
    material("qa-guard", "QA Guard 3100", "Гард / Проходы гарда", [GROUPS[0]["id"]]),
    material("qa-standing", "QA Standing 3100", "Стойка / Броски", []),
    material("qa-private-video", "QA Private 3100", "Позиции / Удержания", [GROUPS[1]["id"]]),
]


def session(role):
    email = f"{role}@matori-smoke.example"
    user = dict(id=f"qa-{role}", email=email, name=COACH if role == "coach" else "Спортсмен QA",
                isCoach=role == "coach", isSuperadmin=False, preferredRole=role,
                verifiedAt=CREATED, createdAt=CREATED)
    return dict(user=user, accessToken=f"qa-access-{role}", refreshToken=f"qa-refresh-{role}")


class Fixture(BaseHTTPRequestHandler):
    def respond(self, status, payload):
        encoded = json.dumps(payload, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def role(self):
        value = self.headers.get("Authorization", "")
        for role in ROLES_BY_EMAIL.values():
            if value == f"Bearer qa-access-{role}":
                return role
        return None

    def do_GET(self):
        parts = urlsplit(self.path)
        if parts.path == "/healthz":
            return self.respond(200, {"ok": True})
        role = self.role()
        if role is None:
            return self.respond(401, {"error": {"code": "unauthorized"}})
        if parts.path == "/api/v1/materials":
            requested = parse_qs(parts.query).get("role")
            if requested != [role]:
                return self.respond(403, {"error": {"code": "invalid_role"}})
            items = [
                record for record in MATERIALS
                if role == "coach" or not record["groupIds"] or ATHLETE_GROUPS.intersection(record["groupIds"])
            ]
            return self.respond(200, {"items": items})
        if parts.path == "/api/v1/groups":
            return self.respond(200, {"items": GROUPS if role == "coach" else GROUPS[:1]})
        if parts.path == "/api/v1/connections":
            connection = dict(id="qa-connection", coachId="qa-coach", coachName=COACH,
                              clubName="Зал QA", createdAt=CREATED)
            return self.respond(200, {"items": [connection] if role == "athlete" else []})
        if parts.path in {
            "/api/v1/sessions", "/api/v1/memberships", "/api/v1/announcements", "/api/v1/progress",
        }:
            return self.respond(200, {"items": []})
        return self.respond(404, {"error": {"code": "unknown_fixture_route"}})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        if self.path == "/api/v1/auth/login":
            email = body.get("email", "")
            password = body.get("password", "")
            role = ROLES_BY_EMAIL.get(email.strip().casefold())
            if role and isinstance(password, str) and password:
                return self.respond(200, session(role))
            return self.respond(401, {"error": {"code": "unauthorized"}})
        if self.path == "/api/v1/auth/refresh":
            for role in ROLES_BY_EMAIL.values():
                if body.get("refreshToken") == f"qa-refresh-{role}":
                    return self.respond(200, session(role))
            return self.respond(401, {"error": {"code": "unauthorized"}})
        if self.path == "/api/v1/auth/logout":
            return self.respond(200, {"ok": True})
        if self.path == "/api/v1/materials" and self.role() == "coach":
            expected = dict(title="QA Assigned 6420", url=DEMO_URL, category="Гард / Проходы гарда",
                            groupIds=[GROUPS[0]["id"]])
            if body != expected:
                print("Unexpected material fields:", sorted(body), flush=True)
                return self.respond(422, {"error": {"code": "unexpected_assignment"}})
            record = material("qa-assignment", body["title"], body["category"], body["groupIds"])
            MATERIALS.insert(0, record)
            print("Verified coach group assignment to qa-foundations", flush=True)
            return self.respond(201, record)
        return self.respond(404, {"error": {"code": "unknown_fixture_route"}})


HTTPServer(("127.0.0.1", 3100), Fixture).serve_forever()
