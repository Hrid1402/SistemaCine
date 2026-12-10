const cfg = window.CINESPOT_CONFIG || {};
const API_BASE = cfg.apiBaseUrl || "";
const COGNITO_URL = `https://cognito-idp.${cfg.cognitoRegion || "sa-east-1"}.amazonaws.com/`;
const CLIENT_ID = cfg.cognitoClientId || "";

let idToken = localStorage.getItem("cinespot_token") || "";
let userEmail = localStorage.getItem("cinespot_email") || "";
let currentUserHash = "";
let movies = [];
let selectedMovie = null;
let selectedSeat = null;
let pendingSeatId = null;
const pendingPaymentKeys = {};
let countdownTimer = null;
let pollTimer = null;
let isPreviewMode = false;

function getIdempotencyKey(showtimeId, seatId) {
  const k = `${showtimeId}#${seatId}`;
  if (!pendingPaymentKeys[k]) {
    pendingPaymentKeys[k] = crypto.randomUUID ? crypto.randomUUID() : `pay-${Date.now()}`;
  }
  return pendingPaymentKeys[k];
}

function clearIdempotencyKey(showtimeId, seatId) {
  delete pendingPaymentKeys[`${showtimeId}#${seatId}`];
}

async function computeUserHash(email) {
  if (!email || !crypto.subtle) return "";
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(email));
  return Array.from(new Uint8Array(buf)).map((b) => b.toString(16).padStart(2, "0")).join("").slice(0, 12);
}

const $ = (id) => document.getElementById(id);

function setMsg(elId, text, isError = false) {
  const el = $(elId);
  if (!el) return;
  el.textContent = text;
  el.className = "msg " + (isError ? "err" : "ok");
}

function parseJwtClaims(token) {
  try {
    const base64 = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    return JSON.parse(atob(base64));
  } catch {
    return {};
  }
}

function isUserAdmin() {
  if (!idToken) return false;
  const claims = parseJwtClaims(idToken);
  const groups = claims["cognito:groups"] || [];
  return groups.includes("Admins") || groups.includes("Admin");
}

function updateNavUI() {
  const emailEl = $("userEmail");
  const loginEl = $("navLogin");
  const logoutEl = $("btnLogout");
  const adminEl = $("navAdmin");

  if (idToken) {
    if (emailEl) {
      emailEl.textContent = userEmail;
      emailEl.classList.remove("hidden");
    }
    if (loginEl) loginEl.classList.add("hidden");
    if (logoutEl) logoutEl.classList.remove("hidden");
    if (adminEl) adminEl.classList.toggle("hidden", !isUserAdmin());
  } else {
    if (emailEl) emailEl.classList.add("hidden");
    if (loginEl) loginEl.classList.remove("hidden");
    if (logoutEl) logoutEl.classList.add("hidden");
    if (adminEl) adminEl.classList.add("hidden");
  }
}

if ($("btnLogout")) {
  $("btnLogout").onclick = () => {
    localStorage.removeItem("cinespot_token");
    localStorage.removeItem("cinespot_email");
    idToken = "";
    userEmail = "";
    if (location.pathname.endsWith("admin.html")) {
      location.href = "index.html";
      return;
    }
    updateNavUI();
  };
}

async function cognitoCall(target, payload) {
  const res = await fetch(COGNITO_URL, {
    method: "POST",
    headers: {
      "Content-Type": "application/x-amz-json-1.1",
      "X-Amz-Target": `AWSCognitoIdentityProviderService.${target}`
    },
    body: JSON.stringify(payload)
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.message || data.__type || "Error de autenticación");
  return data;
}

function buildMockMovies() {
  const makeMatrix = (paidCoords = []) => {
    const paidSet = new Set(paidCoords);
    const matrix = [];
    for (let r = 1; r <= 15; r++) {
      const row = [];
      const letter = String.fromCharCode(64 + r);
      for (let c = 1; c <= 20; c++) {
        const key = `${r}-${c}`;
        row.push({
          fila: r,
          columna: c,
          nombre: `${letter}-${c}`,
          estado: paidSet.has(key) ? "PAID" : "DISPONIBLE"
        });
      }
      matrix.push(row);
    }
    return matrix;
  };
  return [
    {
      showtime_id: "1",
      title: "Oppenheimer",
      room: "Sala 1 - 2D",
      price: 15.0,
      total_seats: 300,
      available_seats: 298,
      poster_url: "../assets/posters/poster_oppenheimer.jpg",
      room_matrix: makeMatrix(["1-1", "1-2"])
    },
    {
      showtime_id: "2",
      title: "La Red Social",
      room: "Sala 2 - 2D",
      price: 12.5,
      total_seats: 300,
      available_seats: 299,
      poster_url: "../assets/posters/poster_la_red_social.png",
      room_matrix: makeMatrix(["2-5"])
    }
  ];
}

// --- Página: Cartelera (index.html) ---
async function loadBillboard(preserveSelection = false) {
  if (!$("moviesGrid")) return;
  try {
    const isLocal = ["localhost", "127.0.0.1", ""].includes(location.hostname);
    if (isLocal && !API_BASE) throw new Error("LOCAL_PREVIEW");
    const res = await fetch(`${API_BASE}/api/cartelera`);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    movies = await res.json();
    isPreviewMode = false;
  } catch {
    movies = buildMockMovies();
    isPreviewMode = true;
  }
  renderMovies();
  if (selectedMovie) {
    const updated = movies.find((m) => m.showtime_id === selectedMovie.showtime_id);
    if (updated) await openMovieSeats(updated, preserveSelection);
  }
}

function renderMovies() {
  const grid = $("moviesGrid");
  grid.innerHTML = "";
  movies.forEach((m) => {
    const card = document.createElement("div");
    card.className = "movie-card";
    card.innerHTML = `
      <img src="${m.poster_url}" alt="${m.title}" />
      <div class="movie-body">
        <h3>${m.title}</h3>
        <div class="meta">${m.room} &middot; $${Number(m.price).toFixed(2)}</div>
        <div class="meta">${m.available_seats} de ${m.total_seats} disponibles</div>
        <button class="btn" type="button" style="margin-top: 6px;">Seleccionar</button>
      </div>
    `;
    card.querySelector("button").onclick = () => openMovieSeats(m, false);
    grid.appendChild(card);
  });
}

async function openMovieSeats(movie, preserveSelection = false, forceRefresh = false) {
  let detail = movie;
  if (!isPreviewMode && (forceRefresh || !movie.room_matrix)) {
    try {
      const res = await fetch(`${API_BASE}/api/cartelera/${movie.showtime_id}`);
      if (res.ok) detail = await res.json();
    } catch {
      // mantiene movie
    }
  }
  selectMovie(detail, preserveSelection);
  if (!pollTimer && !isPreviewMode) {
    pollTimer = setInterval(() => {
      if (selectedMovie) openMovieSeats(selectedMovie, true, true);
    }, 5000);
  }
}

function stopCountdown() {
  if (countdownTimer) {
    clearInterval(countdownTimer);
    countdownTimer = null;
  }
  const wrap = $("countdownWrap");
  if (wrap) wrap.classList.add("hidden");
}

function startCountdown(expiresAtEpoch) {
  stopCountdown();
  if (!expiresAtEpoch) return;
  const wrap = $("countdownWrap");
  const textEl = $("countdownText");
  if (!wrap || !textEl) return;

  wrap.classList.remove("hidden");
  const tick = () => {
    const remaining = Math.max(0, Math.floor(expiresAtEpoch - Date.now() / 1000));
    const mins = String(Math.floor(remaining / 60)).padStart(2, "0");
    const secs = String(remaining % 60).padStart(2, "0");
    textEl.textContent = `${mins}:${secs}`;
    if (remaining <= 0) {
      stopCountdown();
      pendingSeatId = null;
      setMsg("bookingMsg", "La reserva expiró tras 10 minutos.", true);
      if (isPreviewMode && selectedSeat) {
        selectedSeat.estado = "DISPONIBLE";
        delete selectedSeat.expires_at;
        selectMovie(selectedMovie);
      } else {
        loadBillboard(false);
      }
    }
  };
  tick();
  countdownTimer = setInterval(tick, 1000);
}

function showSeatActions(seat, movie) {
  selectedSeat = seat;
  $("selSeatLabel").textContent = seat.nombre;
  $("selSeatPrice").textContent = Number(movie.price).toFixed(2);
  $("actionBar").classList.remove("hidden");

  const loginPrompt = $("loginPrompt");
  if (!idToken) {
    pendingSeatId = null;
    stopCountdown();
    if (loginPrompt) loginPrompt.classList.remove("hidden");
    $("btnReserve").classList.add("hidden");
    $("btnPay").classList.add("hidden");
    $("btnCancel").classList.add("hidden");
    return;
  }

  if (loginPrompt) loginPrompt.classList.add("hidden");
  if (seat.estado === "PENDING_PAYMENT") {
    pendingSeatId = seat.nombre;
    $("btnReserve").classList.add("hidden");
    $("btnPay").classList.remove("hidden");
    $("btnCancel").classList.remove("hidden");
    startCountdown(seat.expires_at);
  } else {
    pendingSeatId = null;
    stopCountdown();
    $("btnReserve").classList.remove("hidden");
    $("btnPay").classList.add("hidden");
    $("btnCancel").classList.add("hidden");
  }
}

function selectMovie(movie, preserveSelection = false) {
  const prevSeatName = preserveSelection && (pendingSeatId || (selectedSeat && selectedSeat.nombre));
  selectedMovie = movie;
  if (!preserveSelection) {
    selectedSeat = null;
    pendingSeatId = null;
    stopCountdown();
    $("actionBar").classList.add("hidden");
    if ($("loginPrompt")) $("loginPrompt").classList.add("hidden");
    $("btnPay").classList.add("hidden");
    $("btnCancel").classList.add("hidden");
    $("btnReserve").classList.add("hidden");
    setMsg("bookingMsg", "");
  }

  $("seatSection").classList.remove("hidden");
  $("selectedMovieTitle").textContent = movie.title;
  $("selectedMovieMeta").textContent = `${movie.room} · $${Number(movie.price).toFixed(2)}`;

  const matrixEl = $("seatMatrix");
  matrixEl.innerHTML = "";
  (movie.room_matrix || []).forEach((row) => {
    const rowDiv = document.createElement("div");
    rowDiv.className = "seat-row";
    row.forEach((s) => {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = `seat ${s.estado}`;
      btn.textContent = s.nombre;
      const isMine = s.estado === "PENDING_PAYMENT" && (!s.owner_hash || (currentUserHash && s.owner_hash === currentUserHash));
      btn.disabled = s.estado !== "DISPONIBLE" && !isMine;
      if (prevSeatName && s.nombre === prevSeatName && (s.estado === "DISPONIBLE" || isMine)) {
        btn.classList.add("selected");
        showSeatActions(s, movie);
      }
      btn.onclick = () => {
        document.querySelectorAll(".seat.selected").forEach((x) => x.classList.remove("selected"));
        btn.classList.add("selected");
        setMsg("bookingMsg", "");
        showSeatActions(s, movie);
      };
      rowDiv.appendChild(btn);
    });
    matrixEl.appendChild(rowDiv);
  });
  if (!preserveSelection) {
    $("seatSection").scrollIntoView({ behavior: "smooth", block: "nearest" });
  }
}

if ($("btnReserve")) {
  $("btnReserve").onclick = async () => {
    if (!selectedMovie || !selectedSeat) return;
    if (!idToken) {
      location.href = "login.html";
      return;
    }
    if (isPreviewMode) {
      selectedSeat.estado = "PENDING_PAYMENT";
      selectedSeat.expires_at = Math.floor(Date.now() / 1000) + 600;
      pendingSeatId = selectedSeat.nombre;
      setMsg("bookingMsg", `Asiento ${pendingSeatId} reservado.`);
      selectMovie(selectedMovie, true);
      return;
    }
    try {
      const res = await fetch(`${API_BASE}/api/reservar`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${idToken}` },
        body: JSON.stringify({
          showtime_id: selectedMovie.showtime_id,
          fila: selectedSeat.fila,
          columna: selectedSeat.columna
        })
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || `Error ${res.status}`);
      pendingSeatId = data.seat.nombre;
      clearIdempotencyKey(selectedMovie.showtime_id, pendingSeatId);
      setMsg("bookingMsg", data.message);
      await loadBillboard(true);
    } catch (err) {
      setMsg("bookingMsg", err.message, true);
    }
  };
}

if ($("btnCancel")) {
  $("btnCancel").onclick = async () => {
    if (!selectedMovie || !pendingSeatId) return;
    if (!idToken) {
      location.href = "login.html";
      return;
    }
    if (isPreviewMode) {
      selectedSeat.estado = "DISPONIBLE";
      setMsg("bookingMsg", `Reserva de ${pendingSeatId} cancelada.`);
      selectMovie(selectedMovie);
      return;
    }
    try {
      const res = await fetch(`${API_BASE}/api/reservar`, {
        method: "DELETE",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${idToken}` },
        body: JSON.stringify({
          showtime_id: selectedMovie.showtime_id,
          seat_id: pendingSeatId
        })
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || `Error ${res.status}`);
      clearIdempotencyKey(selectedMovie.showtime_id, pendingSeatId);
      setMsg("bookingMsg", data.message);
      pendingSeatId = null;
      stopCountdown();
      await loadBillboard(false);
    } catch (err) {
      setMsg("bookingMsg", err.message, true);
    }
  };
}

if ($("btnPay")) {
  $("btnPay").onclick = async () => {
    if (!selectedMovie || !pendingSeatId) return;
    if (isPreviewMode) {
      selectedSeat.estado = "PAID";
      $("btnPay").classList.add("hidden");
      setMsg("bookingMsg", `Pago confirmado para ${pendingSeatId}.`);
      selectMovie(selectedMovie);
      return;
    }
    try {
      const key = getIdempotencyKey(selectedMovie.showtime_id, pendingSeatId);
      const res = await fetch(`${API_BASE}/api/pagar`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${idToken}` },
        body: JSON.stringify({
          showtime_id: selectedMovie.showtime_id,
          seat_id: pendingSeatId,
          idempotency_key: key
        })
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || `Error ${res.status}`);
      clearIdempotencyKey(selectedMovie.showtime_id, pendingSeatId);
      setMsg("bookingMsg", data.message);
      $("btnPay").classList.add("hidden");
      $("btnCancel").classList.add("hidden");
      pendingSeatId = null;
      stopCountdown();
      await loadBillboard(true);
    } catch (err) {
      setMsg("bookingMsg", err.message, true);
    }
  };
}

// --- Página: Login (login.html) ---
document.querySelectorAll(".tab").forEach((tab) => {
  tab.onclick = () => {
    document.querySelectorAll(".tab").forEach((t) => t.classList.remove("active"));
    tab.classList.add("active");
    ["login", "register", "confirm"].forEach((name) => {
      const f = $(`${name}Form`);
      if (f) f.classList.toggle("hidden", tab.dataset.tab !== name);
    });
    setMsg("authMsg", "");
  };
});

if ($("loginForm")) {
  $("loginForm").onsubmit = async (e) => {
    e.preventDefault();
    try {
      const email = $("loginEmail").value.trim();
      const password = $("loginPassword").value;
      const isLocal = ["localhost", "127.0.0.1", ""].includes(location.hostname);
      if (isLocal && !API_BASE) {
        idToken = "preview-jwt-token";
        userEmail = email;
      } else {
        const data = await cognitoCall("InitiateAuth", {
          AuthFlow: "USER_PASSWORD_AUTH",
          ClientId: CLIENT_ID,
          AuthParameters: { USERNAME: email, PASSWORD: password }
        });
        idToken = data.AuthenticationResult.IdToken;
        userEmail = email;
      }
      localStorage.setItem("cinespot_token", idToken);
      localStorage.setItem("cinespot_email", userEmail);
      location.href = "index.html";
    } catch (err) {
      setMsg("authMsg", err.message, true);
    }
  };
}

if ($("registerForm")) {
  $("registerForm").onsubmit = async (e) => {
    e.preventDefault();
    try {
      const email = $("regEmail").value.trim();
      const password = $("regPassword").value;
      await cognitoCall("SignUp", { ClientId: CLIENT_ID, Username: email, Password: password });
      $("confEmail").value = email;
      setMsg("authMsg", "Código enviado a tu correo. Confirma tu cuenta en la pestaña Confirmar.");
    } catch (err) {
      setMsg("authMsg", err.message, true);
    }
  };
}

if ($("confirmForm")) {
  $("confirmForm").onsubmit = async (e) => {
    e.preventDefault();
    try {
      await cognitoCall("ConfirmSignUp", {
        ClientId: CLIENT_ID,
        Username: $("confEmail").value.trim(),
        ConfirmationCode: $("confCode").value.trim()
      });
      setMsg("authMsg", "Cuenta confirmada. Ya puedes iniciar sesión.");
    } catch (err) {
      setMsg("authMsg", err.message, true);
    }
  };
}

// --- Página: Admin (admin.html) ---
if (location.pathname.endsWith("admin.html") && !isUserAdmin()) {
  location.href = "index.html";
}

async function loadAdminCatalog() {
  const movieSel = $("stMovieId");
  const roomSel = $("stRoomId");
  if (!movieSel || !roomSel) return;
  try {
    const res = await fetch(`${API_BASE}/api/admin`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${idToken}` },
      body: JSON.stringify({ action: "list_catalog" })
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `Error ${res.status}`);

    movieSel.innerHTML = data.movies.map((m) => `<option value="${m.id}">${m.title} (${m.duration_minutes} min)</option>`).join("") || '<option value="">Sin películas</option>';
    roomSel.innerHTML = data.rooms.map((r) => `<option value="${r.id}">${r.name} (${r.total_rows}x${r.total_columns})</option>`).join("") || '<option value="">Sin salas</option>';
  } catch (err) {
    setMsg("adminMsg", err.message, true);
  }
}

async function callAdmin(payload) {
  try {
    const res = await fetch(`${API_BASE}/api/admin`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${idToken}` },
      body: JSON.stringify(payload)
    });
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || `Error ${res.status}`);
    setMsg("adminMsg", data.message);
    if (payload.action === "create_room" || payload.action === "create_movie") {
      await loadAdminCatalog();
    }
  } catch (err) {
    setMsg("adminMsg", err.message, true);
  }
}

if ($("adminRoomForm")) {
  $("adminRoomForm").onsubmit = (e) => {
    e.preventDefault();
    callAdmin({
      action: "create_room",
      name: $("roomName").value,
      total_rows: Number($("roomRows").value),
      total_columns: Number($("roomCols").value)
    });
  };
}

if ($("adminMovieForm")) {
  $("adminMovieForm").onsubmit = async (e) => {
    e.preventDefault();
    const fileInput = $("moviePosterFile");
    const file = fileInput && fileInput.files[0];
    if (!file) return setMsg("adminMsg", "Selecciona una imagen de póster.", true);

    try {
      setMsg("adminMsg", "Subiendo póster...");
      const upRes = await fetch(`${API_BASE}/api/admin`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${idToken}` },
        body: JSON.stringify({
          action: "get_upload_url",
          filename: file.name,
          content_type: file.type || "image/jpeg"
        })
      });
      const upData = await upRes.json();
      if (!upRes.ok) throw new Error(upData.error || `Error ${upRes.status}`);

      const putRes = await fetch(upData.upload_url, {
        method: "PUT",
        headers: { "Content-Type": file.type || "image/jpeg" },
        body: file
      });
      if (!putRes.ok) throw new Error("No se pudo subir la imagen a S3.");

      await callAdmin({
        action: "create_movie",
        title: $("movieTitle").value,
        poster_key: upData.poster_key,
        duration_minutes: Number($("movieDuration").value)
      });
    } catch (err) {
      setMsg("adminMsg", err.message, true);
    }
  };
}

if ($("adminShowtimeForm")) {
  const stStart = $("stStart");
  if (stStart && !stStart.value) {
    stStart.value = "2026-12-10T20:00";
  }
  $("adminShowtimeForm").onsubmit = (e) => {
    e.preventDefault();
    const rawTime = $("stStart").value;
    const formattedTime = rawTime.includes("T") ? `${rawTime.replace("T", " ")}:00` : rawTime;
    callAdmin({
      action: "create_showtime",
      movie_id: Number($("stMovieId").value),
      room_id: Number($("stRoomId").value),
      price: Number($("stPrice").value),
      start_time: formattedTime
    });
  };
}

(async () => {
  currentUserHash = await computeUserHash(userEmail);
  updateNavUI();
  loadBillboard();
  if (location.pathname.endsWith("admin.html") && isUserAdmin()) {
    loadAdminCatalog();
  }
})();
