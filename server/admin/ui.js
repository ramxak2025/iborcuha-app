"use strict";

const byId = id => document.getElementById(id);
let csrfToken;
const pages = { users: { page: 1, hasMore: false }, clubs: { page: 1, hasMore: false }, audit: { page: 1, hasMore: false } };
let search = "";

function status(message = "", error = false) {
  byId("status").textContent = message;
  byId("status").classList.toggle("error", error);
}
async function request(path, method = "GET", data) {
  const headers = {};
  if (method !== "GET") {
    headers["Content-Type"] = "application/json";
    if (csrfToken) headers["X-CSRF-Token"] = csrfToken;
  }
  const response = await fetch(path, { method, headers, body: data === undefined ? undefined : JSON.stringify(data) });
  const result = await response.json();
  if (!response.ok) {
    if (response.status === 401 && path !== "/admin/login") showLogin();
    throw new Error(result.error?.message ?? "Не удалось выполнить запрос");
  }
  return result;
}
function showLogin() {
  csrfToken = undefined;
  byId("login").hidden = false;
  byId("logout").hidden = true;
  byId("dashboard").hidden = true;
  for (const id of ["summary", "users", "clubs", "audit"]) byId(id).replaceChildren();
}
async function showDashboard(session) {
  csrfToken = session.csrfToken;
  byId("login").hidden = true;
  byId("logout").hidden = false;
  byId("dashboard").hidden = false;
  status();
  await Promise.all([loadSummary(), loadPage("users"), loadPage("clubs"), loadPage("audit")]);
}
const overview = {
  accounts: "Аккаунты", coaches: "Тренеры", disabled: "Заблокированы", unverified: "Ждут подтверждения",
  groups: "Группы", clubs: "Клубы", sessions: "Занятия", mailPending: "Письма в очереди",
  pushPending: "Push в очереди", deliveryErrors: "Ошибки доставки за сутки",
  smtpConfigured: "SMTP", apnsConfigured: "APNs",
};
const actions = {
  owner_login: "Вход", owner_logout: "Выход", account_disabled: "Блокировка",
  account_enabled: "Разблокировка", club_created: "Создание клуба", club_updated: "Изменение клуба",
  club_archived: "Архивация клуба", club_coach_assigned: "Назначение тренера",
  club_coach_unassigned: "Снятие тренера", owner_granted_cli: "Назначение владельца", owner_revoked_cli: "Отзыв прав владельца",
};

async function loadSummary() {
  const data = await request("/admin/summary");
  const cards = Object.entries(overview).map(([field, label]) => {
    const card = document.createElement("div");
    const term = document.createElement("dt");
    term.textContent = label;
    const value = document.createElement("dd");
    value.textContent = typeof data[field] === "boolean" ? data[field] ? "Настроено" : "Нет настроек" : data[field];
    card.append(term, value);
    return card;
  });
  byId("summary").replaceChildren(...cards);
}

function rowWithCells(values) {
  const row = document.createElement("tr");
  for (const value of values) {
    const cell = row.insertCell();
    if (value instanceof HTMLElement) cell.append(value);
    else cell.textContent = value;
  }
  return row;
}
function userRow(user) {
  const role = user.isSuperadmin ? "Владелец" : user.isCoach ? "Тренер" : "Спортсмен";
  const state = user.deletedAt ? "Удалён" : user.disabledAt ? "Заблокирован" : user.verifiedAt ? "Активен" : "Не подтверждён";
  let action = "—";
  if (!user.isSuperadmin && !user.deletedAt) {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "secondary";
    button.textContent = user.disabledAt ? "Разблокировать" : "Заблокировать";
    button.addEventListener("click", async () => {
      if (!user.disabledAt && !window.confirm(`Заблокировать аккаунт «${user.name}»?`)) return;
      button.disabled = true;
      status();
      try {
        await request(`/admin/users/${encodeURIComponent(user.id)}`, "PATCH", { disabled: !user.disabledAt });
        await Promise.all([loadSummary(), loadPage("users"), loadPage("clubs"), loadPage("audit")]);
      } catch (error) {
        status(error.message, true);
        button.disabled = false;
      }
    });
    action = button;
  }
  return rowWithCells([user.name, user.email ?? "—", role, state, action]);
}

const dateTime = new Intl.DateTimeFormat("ru-RU", { dateStyle: "short", timeStyle: "short" });
function auditRow(entry) {
  return rowWithCells([dateTime.format(new Date(entry.createdAt)), entry.actorName, actions[entry.action] ?? entry.action,
    entry.targetName ?? "—", entry.clubName ?? "—"]);
}
const coachCount = new Intl.NumberFormat("ru-RU");
const openClubs = new Set();

function makeElement(tag, text) {
  const element = document.createElement(tag);
  if (text) element.textContent = text;
  return element;
}

function clubButton(label, type = "button") {
  const button = makeElement("button", label);
  button.className = "secondary";
  button.type = type;
  return button;
}

function clubField(label, name, value = "", type = "text") {
  const wrapper = makeElement("label", label);
  const input = document.createElement("input");
  Object.assign(input, { name, value, type, required: true, maxLength: type === "email" ? 254 : 160 });
  wrapper.append(input);
  return wrapper;
}

async function applyClubChange(button, action, refresh = () => loadPage("clubs")) {
  button.disabled = true;
  status();
  try {
    await action();
    await Promise.all([loadSummary(), refresh(), loadPage("audit", 1)]);
  } catch (error) {
    status(error.message, true);
  } finally {
    button.disabled = false;
  }
}

function clubCard(club) {
  const clubPath = `/admin/clubs/${encodeURIComponent(club.id)}`;
  const detail = document.createElement("details");
  const heading = makeElement("summary", club.name);
  heading.append(makeElement("span", `${club.city} · Тренеров: ${coachCount.format(club.coachCount)}${club.archivedAt ? " · Архив" : ""}`));
  const body = document.createElement("div");
  body.className = "club-body";
  detail.append(heading, body);

  if (!club.archivedAt) {
    const edits = document.createElement("form");
    edits.className = "club-form";
    const save = clubButton("Сохранить", "submit");
    const archive = clubButton("В архив");
    edits.append(clubField("Название", "name", club.name), clubField("Город", "city", club.city), save, archive);
    edits.addEventListener("submit", event => {
      event.preventDefault();
      applyClubChange(save, () => request(clubPath, "PATCH", Object.fromEntries(new FormData(edits))));
    });
    archive.addEventListener("click", () => {
      if (window.confirm(`Переместить клуб «${club.name}» в архив?`)) {
        applyClubChange(archive, () => request(clubPath, "DELETE", {}));
      }
    });
    const assign = document.createElement("form");
    assign.className = "club-form";
    const add = clubButton("Назначить тренера", "submit");
    assign.append(clubField("Электронная почта тренера", "email", "", "email"), add);
    assign.addEventListener("submit", event => {
      event.preventDefault();
      applyClubChange(add, () => request(`${clubPath}/coaches`, "PUT", Object.fromEntries(new FormData(assign))));
    });
    body.append(edits, assign);
  }

  const roster = document.createElement("ul");
  roster.className = "club-roster";
  const controls = document.createElement("nav");
  controls.className = "pagination";
  controls.setAttribute("aria-label", `Страницы тренеров клуба «${club.name}»`);
  const previous = clubButton("Назад");
  const next = clubButton("Далее");
  const position = makeElement("span");
  controls.append(previous, position, next);
  body.append(roster, controls);
  let page = 1;
  let loaded = false;
  async function loadRoster(target = 1) {
    previous.disabled = next.disabled = true;
    const data = await request(`${clubPath}/coaches?page=${target}`);
    if (target > 1 && data.items.length === 0) return loadRoster(target - 1);
    page = data.page;
    loaded = true;
    roster.replaceChildren(...data.items.map(coach => {
      const row = document.createElement("li");
      const label = makeElement("span", `${coach.name} · ${coach.email}${coach.disabledAt ? " · Заблокирован" : ""}`);
      const unassign = clubButton("Снять");
      unassign.setAttribute("aria-label", `Снять тренера ${coach.name}`);
      unassign.addEventListener("click", () =>
        applyClubChange(unassign, () => request(`${clubPath}/coaches/${encodeURIComponent(coach.id)}`, "DELETE", {})));
      row.append(label, unassign);
      return row;
    }));
    if (!data.items.length) roster.append(makeElement("li", "Тренеров в клубе нет"));
    position.textContent = `Страница ${page}`;
    previous.disabled = page === 1;
    next.disabled = !data.hasMore;
    controls.hidden = page === 1 && !data.hasMore;
  }
  previous.addEventListener("click", () => loadRoster(page - 1).catch(error => status(error.message, true)));
  next.addEventListener("click", () => loadRoster(page + 1).catch(error => status(error.message, true)));
  detail.addEventListener("toggle", () => {
    if (detail.open) {
      openClubs.add(club.id);
      if (!loaded) loadRoster().catch(error => status(error.message, true));
    } else {
      openClubs.delete(club.id);
    }
  });
  detail.open = openClubs.has(club.id);
  return detail;
}

async function loadPage(name, page = pages[name].page) {
  const state = pages[name];
  const query = new URLSearchParams({ page: String(page) });
  if (name === "users" && search) query.set("search", search);
  const started = (state.requestNumber ?? 0) + 1;
  state.requestNumber = started;
  const data = await request(`/admin/${name}?${query}`);
  if (state.requestNumber !== started) return;
  state.page = page;
  state.hasMore = data.hasMore;
  if (name === "clubs") {
    byId(name).replaceChildren(...(data.items.length ? data.items.map(clubCard) : [makeElement("p", "Клубов пока нет")]));
  } else {
    const rows = data.items.map(name === "users" ? userRow : auditRow);
    if (!rows.length) {
      const empty = rowWithCells(["Записей нет"]);
      empty.firstElementChild.colSpan = 5;
      rows.push(empty);
    }
    byId(name).replaceChildren(...rows);
  }
  byId(`${name}-page`).textContent = `Страница ${page}`;
  byId(`${name}-prev`).disabled = page === 1;
  byId(`${name}-next`).disabled = !state.hasMore;
}
for (const name of Object.keys(pages)) {
  for (const [direction, offset] of [["prev", -1], ["next", 1]]) {
    byId(`${name}-${direction}`).addEventListener("click", () => {
      loadPage(name, pages[name].page + offset).catch(error => status(error.message, true));
    });
  }
}
byId("club-create").addEventListener("submit", event => {
  event.preventDefault();
  const form = event.target;
  const button = form.querySelector("button");
  applyClubChange(button, async () => {
    await request("/admin/clubs", "POST", Object.fromEntries(new FormData(form)));
    form.reset();
  }, () => loadPage("clubs", 1));
});
byId("search-form").addEventListener("submit", event => {
  event.preventDefault();
  search = byId("search").value.trim();
  loadPage("users", 1).catch(error => status(error.message, true));
});
byId("login-form").addEventListener("submit", async event => {
  event.preventDefault();
  const form = event.target;
  const button = form.querySelector("button");
  button.disabled = true;
  status();
  try {
    const session = await request("/admin/login", "POST", Object.fromEntries(new FormData(form)));
    form.reset();
    await showDashboard(session);
  } catch (error) {
    status(error.message, true);
  } finally {
    button.disabled = false;
  }
});
byId("logout").addEventListener("click", async () => {
  try {
    await request("/admin/logout", "POST", {});
    showLogin();
    status();
  } catch (error) {
    status(error.message, true);
  }
});
request("/admin/session").then(session => {
  showDashboard(session).catch(error => status(error.message, true));
}, () => {
  showLogin();
  status();
});
