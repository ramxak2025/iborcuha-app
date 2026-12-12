"use strict";

const action = document.documentElement.dataset.action;
const token = new URLSearchParams(window.location.hash.slice(1)).get("token");
const status = document.getElementById("status");
const form = document.querySelector("form");
const appLink = document.getElementById("open-app");

if (!token || !/^[A-Za-z0-9_-]{43}$/.test(token)) {
  status.textContent = "Ссылка недействительна. Запросите новое письмо в приложении.";
} else {
  history.replaceState(null, "", window.location.pathname);
  form.hidden = false;
  appLink.href = `iborcuha://${action}?token=${encodeURIComponent(token)}`;
  appLink.hidden = false;
  form.addEventListener("submit", async event => {
    event.preventDefault();
    const button = form.querySelector("button");
    button.disabled = true;
    status.textContent = "";
    try {
      const body = { token, password: new FormData(form).get("password") };
      const reply = await fetch(`/api/v1/auth/${action}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });
      const result = await reply.json();
      if (!reply.ok) throw new Error(result.error?.message ?? "Повторите попытку");
      status.textContent = action === "verify" ? "Почта подтверждена. Войдите в приложение." : "Пароль изменён. Войдите с новым паролем.";
      form.reset();
      form.hidden = true;
      appLink.hidden = true;
    } catch (error) {
      status.textContent = error.message;
      button.disabled = false;
    }
  });
}
