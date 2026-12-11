/* =========================================================================
   Mario Clone — World 1-1 (NES). Vanilla JS + Canvas. No external deps.
   SOL[r][c] is a dense int grid, cell size T logical px; GROUND_ROW = 7.
   Pass B appends behavior via edit anchors; everything closes `})();`.
   ========================================================================= */
(function () {
'use strict';

/* ---- units & canvas ------------------------------------------------- */
var T = 16;
var LW = 25 * T;
var LH = 15 * T;
var GROUND_ROW = 7;
var LEVEL_W = 360;

var cv = document.getElementById('game');
cv.width = LW * 2;
cv.height = LH * 2;
var ctx = cv.getContext('2d');
ctx.imageSmoothingEnabled = false;

var buf = document.createElement('canvas');
buf.width = LW;
buf.height = LH;
var g = buf.getContext('2d');
g.imageSmoothingEnabled = false;

function drawScaled() {
  ctx.clearRect(0, 0, cv.width, cv.height);
  ctx.drawImage(buf, 0, 0, cv.width, cv.height);
}

/* ---- tile types ----------------------------------------------------- */
var GROUND = 1, BRICK = 2, Q_COIN = 3, Q_POWERUP = 4, STEP = 6;

/* ---- colours -------------------------------------------------------- */
var COL = {
  sky: '#5c94fc', ground: '#c9591f', land: '#e3a06a', brick: '#b8571f',
  gold: '#e5a00a', use: '#8a5a2a', coin: '#fcb010', pipe: '#00a800',
  pipeDk: '#007800', pipeHi: '#80d010', white: '#ffffff', black: '#000000',
  red: '#e40000', brown: '#8a4a1f'
};

/* =====================================================================
   LEVEL DATA — procedural World 1-1. SOLIDS Set keyed "r,c".
   ===================================================================== */
var SOLIDS = new Map();
function solidKey(r, c) { return r * 7919 + c; }
function isSolid(r, c) { return SOLIDS.has(solidKey(r, c)) ? SOLIDS.get(solidKey(r, c)) : 0; }

var LEVEL_W = 360;
var coins = [];      // {x,y,got}
var enemies = [];    // runtime enemy objects
var pipes = [];      // {col, top, h}
var decos = [];      // parallax hills/clouds
var flagX = 0;
var itemBlobs = [];  // mushroom/star rising/walking

function buildLevel() {
  SOLIDS = new Map();
  coins = []; enemies = []; pipes = []; decos = []; itemBlobs = []; LEVEL_W = 360;

  function land(x1, x2) { for (var c = x1; c <= x2; c++) addSurface(c); }
  function addSurface(c) { SOLIDS.add && null; addSolid(GROUND_ROW, c, GROUND); }
  function addSolid(r, c, t) { if (!SOLIDS.has(solidKey(r, c))) SOLIDS.set(solidKey(r, c), t); }

  // ---- full layout of 1-1: flat platforms with gaps and stairs ----
  land(0, 24);           // opening + first Goomba row
  land(30, 95);          // segment after the pit
  land(101, 158);        // pipes segment
  land(164, 232);        // second gap then ground
  land(238, 300);        // third area (star run)
  land(306, 360);        // final approach

  // ---- scattered question blocks ----
  placeBlock(40, GROUND_ROW - 3, Q_COIN);
  placeBlock(120, GROUND_ROW - 3, Q_POWERUP);

  // scattered grounded enemies across the world
  addEnemy('goomba', 44, GROUND_ROW);
  addEnemy('goomba', 96, GROUND_ROW);
  addEnemy('goomba', 180, GGROUND?GROUND_ROW:GROUND_ROW);
  addEnemy('goomba', 210, GROUND_ROW);
  addEnemy('goomba', 236, GROUND_ROW);
  addEnemy('koopa', 262, GROUND_ROW);

  for (var j = 0; j < 6; j++) {
    var bx = 40 + j * 51;
    for (var a = 0; a < 3; a++) coins.push({ x: bx + 8 + a * 12, y: GROUND_ROW * T - 44 - a * 16 });
  }

  flagX = 355;

  // decorative hills + clouds (added in render as parallax)
  decos = [];
  for (var i = 0; i < LEVEL_W; i += 60) {
    decos.push({ kind: 'cloud', x: i + ((i % 3 === 0) ? 20 : 45), y: GROUND_ROW * T - 110 });
  }
}

/* ---- block primitive ------------------------------------------------ */
function placeBlock(x, row, type) { SOLIDS.add && null; addSolid(row, x, type); }

/* ---- game state ----------------------------------------------------- */
var game = { mode: 'title', score: 0, lives: 3, timeLeft: 400, xCoin: 0 };
var flagDown = false;
// @ANCHOR

/* ---- pickups -------------------------------------------------------- */
function updateCoins() {
  for (var i = coins.length - 1; i >= 0; i--) {
    var c = coins[i];
    if (!c.got) {
      var ox = c.x, oy = c.y;
      if (player.x < ox + 12 && player.x + playerW() > ox && player.y < oy + 12 && player.y + playerH() > oy) {
        c.got = true; coins.splice(i, 1); game.score += 200; game.xCoin++;
        if (game.xCoin % 100 === 0) { game.lives++; addFloatText(player.x, player.y - 30, '1UP'); }
      }
    }
  }
}
// @ANCHOR

/* ---- enemies -------------------------------------------------------- */
// COLLIDE
var floatTexts = [];
function addFloatText(x, y, txt) { floatTexts.push({ x: x, y: y, life: 45, txt: txt }); }
function updateFloatLoop() { for (var i = floatTexts.length - 1; i >= 0; i--) { var f = floatTexts[i]; f.life--; f.y -= 0.4; if (f.life <= 0) floatTexts.splice(i, 1); } }
function updateCollideEnemies() {
  for (var i = enemies.length - 1; i >= 0; i--) {
    var e = enemies[i];
    if (e.flat) { if (!e._deadTimer) e._deadTimer = 30; e._deadTimer--; if (e._deadTimer <= 0) enemies.splice(i, 1); continue; }
    var ex = e.x, ey = e.y;
    if (player.x < ex + 10 && player.x + playerW() > ex && player.y < ey + e.h && player.y + playerH() > ey) {
      if (player.vy > 0) { e.flat = true; enemies.splice(i, 1); player.vy = 7.5; addFloatText(ex, ey - 20, '100'); }
      else if (player.invuln === 0) { takeDamage(); }
    }
  }
}
function takeDamage() {
  if (player.power !== 'small') { player.power = 'small'; player.invuln = 75; addFloatText(player.x, player.y - 30, '-'); }
  else loseLife();
}

/* ---- rendering ----------------------------------------------------- */
var camX = 0;
function drawBackground(b) {
  b.fillStyle = COL.sky; b.fillRect(0, 0, LW, LH);
  // clouds (parallax)
  for (var i = 0; i < decos.length; i++) { var d = decos[i]; if (d.kind === 'cloud') { var cx = d.x - camX * 0.5; if (cx > -120 && cx < LW + 60) bFillCloud(b, cx, d.y); } }
}
function bFillCloud(b, x, y) { b.fillStyle = '#ffffff'; b.fillRect(x + 8, y, 24, 8); b.fillRect(x, y + 8, 40, 8); b.fillRect(x + 12, y - 6, 18, 6); }
function drawHills(b) { for (var i = 0; i < decos.length; i++) { var d = decos[i]; if (d.kind === 'hill') { var hx = d.x - camX * 0.7; if (hx > -80 && hx < LW + 40) bFillHill(b, hx, d.y); } } }
function bFillHill(b, x, y) { b.fillStyle = '#3fb54a'; b.beginPath(); b.moveTo(x - 40, y); b.lineTo(x, y - 24); b.lineTo(x + 40, y); b.closePath(); b.fill(); b.fillStyle = COL.pipeDk; b.fillRect(x - 40, y, 80, 6); }

function drawTiles(b) {
  var scX = Math.floor(camX / T), ex = Math.floor((camX + LW) / T);
  for (var r = 0; r < ROWS; r++) for (var c = scX; c <= ex; c++) {
    var t = isSolid(r, c); if (!t) continue;
    var sx = c * T - camX, sy = r * T;
    if (t === GROUND) { b.fillStyle = COL.ground; b.fillRect(sx, sy, T + 1, T); b.fillStyle = '#00a800'; b.fillRect(sx, sy, T + 1, 4); }
    else if (t === Q_COIN) { b.fillStyle = COL.gold; b.fillRect(sx, sy, T, T); b.strokeStyle = COL.use; b.lineWidth = 3; b.strokeRect(sx + 2, sy + 2, T - 4, T - 4); fillCoin(b, sx, sy); }
    else if (t === Q_POWERUP) { b.fillStyle = COL.gold; b.fillRect(sx, sy, T, T); b.strokeStyle = COL.use; b.lineWidth = 3; b.strokeRect(sx + 2, sy + 2, T - 4, T - 4); }
    else if (t === Q_STAR) { b.fillStyle = '#ffffff'; b.fillRect(sx, sy, T, T); }
    else if (t === STEP) { b.fillStyle = COL.brick; b.fillRect(sx, sy, T + 1, T + 1); }
  }
}
function fillCoin(b, sx, sy) { b.fillStyle = '#000'; b.font = 'bold 12px monospace'; b.fillText('?', sx + 5, sy + 13); }

function drawItems(b) {
  for (var i = enemies.length - 1; i >= 0; i--) { var e = enemies[i]; var exx = e.x - camX; if (e.flat) b.fillStyle = '#000' /* placeholder */; drawEnemy(b, e); }
  for (var j = 0; j < floatTexts.length; j++) { var f = floatTexts[j]; b.fillStyle = '#fff'; b.font = 'bold 12px monospace'; b.fillText(f.txt, f.x - camX, f.y); }
}
function drawEnemy(b, e) { if (e.x - camX < -20 || e.x - camX > LW + 20) return; var exx = e.x - camX, ey = e.y;
  if (e.type === 'goomba') { b.fillStyle = COL.brown; b.fillRect(exx, ey, 12, 18); b.fillStyle = '#fff'; b.fillRect(exx + 3, ey + 4, 2, 3); b.fillRect(exx + 7, ey + 4, 2, 3); }
  else if (e.type === 'koopa') { b.fillStyle = COL.ground; b.fillRect(exx, ey, 14, 22); b.fillStyle = '#00a800'; b.fillRect(exx + 2, ey + 2, 10, 8); }
}

function drawPlayer(b, t) { var px = player.x - camX, py = player.y;
  if (player.dead) b.globalAlpha = 0.7;
  if (t === 'dead' || !player.dead) { b.fillStyle = COL.red; b.fillRect(px, py, playerW(), playerH()); b.fillStyle = '#fff'; b.fillRect(px + 4, py + 6, playerW() - 8, 4); }
  b.globalAlpha = 1;
}

function drawHUD(b) {
  b.font = 'bold 14px monospace'; b.textBaseline = 'top';
  b.fillStyle = '#fff'; b.fillText('x' + game.lives, 20, 8);
  b.fillText('WORLD 1-1', LW / 2 - 45, 8);
  b.textAlign = 'right';
  b.fillText(pad(game.score), LW - 90, 8);
  b.fillText(String(Math.max(0, Math.floor(game.timeLeft))), LW - 20, 8);
  b.textAlign = 'left'; b.textBaseline = 'alphabetic';
}
function pad(n) { var s = String(Math.floor(n)); while (s.length < 6) s = '0' + s; return s; }

function drawScreen(b) { if (game.mode === 'title') drawTitle(b); else if (game.mode === 'cleared' || game.mode === 'over') drawEnd(b); else if (game.mode === 'pause') drawPause(b); }
function drawTitle(b) { b.fillStyle = 'rgba(0,0,0,.55)'; b.fillRect(0, 0, LW, LH); b.fillStyle = '#fff'; b.font = 'bold 40px monospace'; b.fillText('MARIO CLONE', LW / 2 - 160, 120); b.font = 'bold 18px monospace'; b.fillText('PRESS START (Space)', LW / 2 - 135, 220); bFillCastle(b, 40, LH - 70); }
function drawEnd(b) { b.fillStyle = 'rgba(0,0,0,.6)'; b.fillRect(0, 0, LW, LH); b.fillStyle = '#fff'; b.font = 'bold 32px monospace'; b.fillText(game.mode === 'over' ? 'GAME OVER : ' + pad(game.score) : 'LEVEL CLEARED', LW / 2 - 240, 150); }
function drawPause(b) { b.fillStyle = 'rgba(0,0,0,.6)'; b.fillRect(0, 0, LW, LH); b.fillStyle = '#fff'; b.font = 'bold 30px monospace'; b.fillText('PAUSED', LW / 2 - 70, LH / 2 - 15); }
function bFillCastle(b, x, y) { b.fillStyle = COL.ground; b.fillRect(x, y, 80, 40); b.fillStyle = '#fff'; b.fillRect(x + 30, y + 16, 20, 24); b.strokeStyle = COL.use; b.lineWidth = 2; b.strokeRect(x, y, 80, 40); }

function draw(b) {
  b.clearRect(0, 0, LW, LH);
  if (game.mode === 'title') { // no world tiles on title
    drawBackground(b); drawHills(b); drawScreen(b); return;
  }
  camX = clamp(player.x - LW / 3, 0, Math.max(0, LEVEL_W * T - LW));
  if (player.x > flagX * T) { player.x = flagX * T; /* reached pole */ }
  drawBackground(b); drawHills(b); drawTiles(b); drawItems(b); drawHUD(b); drawScreen(b);
}

/* ---- loop ------------------------------------------------------------ */
var stepTime = 1 / 60, lastT = 0, acc = 0, running = false;
function clamp(v, a, b) { return v < a ? a : (v > b ? b : v); }
function startGame() { game.mode = 'play'; game.score = 0; game.lives = 3; game.timeLeft = 400; game.xCoin = 0; player.x = 2 * T; player.y = GROUND_ROW * T; player.vx = player.vy = 0; player.dead = false; player.power = 'small'; player.invuln = 0; buildLevel(); }
function rebuildLevel() { coins.length = 0; enemies.length = 0; SOLIDS = new Map(); /* handled by buildLevel */ levelReady = true; }
function boot() { running = true; lastT = performance.now(); requestAnimationFrame(animate); }
function animate(now) {
  var dt = (now - lastT) / 1000; lastT = now; acc += dt; if (dt > 0.25) dt = 0.25;
  while (acc >= stepTime) { fixedUpdate(); acc -= stepTime; }
  draw(buf.getContext('2d')); // render at buffer resolution then scale up
  drawScaled();
  requestAnimationFrame(animate);
}
function fixedUpdate() {
  if (game.mode === 'play' || game.mode === 'cleared') {
    updatePlayer();
    updateCollideEnemies();
    updateCoins();
    updateFloatLoop();
    updateEnemies();
    for (var i = enemies.length - 1; i >= 0; i--) resolveGrounded(enemies[i]);
    if (game.timeLeft > 0) game.timeLeft -= stepTime;
    if (player.x >= flagX * T - 4 && game.mode === 'play') { game.mode = 'cleared'; }
  }  if (game.mode === 'cleared') { // simple pause on results screen handled by input
    return;
  }
}

buildLevel();
boot();
})();
function loseLife() { if (game.lives <= 1) { game.mode = 'over'; } else { game.lives--; rebuildWorld(); } }
var enemyCounter = 0;
function addEnemy(type, x, row) {
  var e = { id: ++enemyCounter, type: type, x: x, y: (row - 1) * T, vx: 0.5, h: 22, body: 1, shell: false };
  // settle onto ground
  for (var s = 0; s < 60 && !solidAt(e.x + 4, e.y + e.h + 2, 8, 2); s++) e.y++;
  enemies.push(e);
}
function resolveGrounded(e) {
  if (!solidAt(e.x + 3, e.y + e.h + 2, 6, 2)) { e.y += 1; }
}
function updateEnemies() {
  for (var i = enemies.length - 1; i >= 0; i--) {
    var e = enemies[i];
    if (!e.flat) {
      resolveGrounded(e);
      // walk, turn on walls or ledges
      var ahead = solidAt(e.x + (e.vx > 0 ? 8 : -4), e.y + 6, 4, 10);
      if (ahead || !solidAt(e.x + 3, e.y + e.h + 2, 4, 2)) { e.vx = -e.vx; }
    }
  }
}


/* ---- player + physics ---------------------------------------------- */
var GRAV_FALL = 0.42, GRAV_RISE = 0.10;
var MAX_FALL = 3.6, ACCEL = 0.2, FRICTION = 0.15, MAXWALK = 2.2, MAXRUN = 3.7;
var player = { x: 3 * T, y: GROUND_ROW * T - 28, w: 12, h: 26, vx: 0, vy: 0, onGround: false, facing: 1, power: 'small', invuln: 0 };

function playerW() { return player.power === 'small' ? 12 : 18; }
function playerH() { return player.power === 'small' ? 26 : 52; }

function updatePlayer() {
  var w = playerW(), h = playerH();
  // horizontal drive toward target speed
  var run = (keys['shift']) || keys['b'];
  var maxT = run ? MAXRUN : MAXWALK;
  if (keys['arrowright'] || keys['d']) { player.facing = 1; player.vx += ACCEL * (run ? 1.5 : 1); if (player.vx > maxT) player.vx = maxT; }
  else if (keys['arrowleft'] || keys['a']) { player.facing = -1; player.vx -= ACCEL * (run ? 1.5 : 1); if (player.vx < -maxT) player.vx = -maxT; }
  else { player.vx -= Math.min(Math.abs(player.vx), FRICTION) * (player.vx >= 0 ? 1 : -1); if (Math.abs(player.vx) < FRICTION) player.vx = 0; }

  // gravity: lighter while rising+holding (variable jump height)
  if (!player.dead && player.vy < 0) { player.vy += (jumpHeld ? GRAV_RISE : GRAV_FALL); } else { player.vy += GRAV_FALL; }
  if (player.vy > MAX_FALL) player.vy = MAX_FALL;

  // resolve collisions, stop at first solid tile
  var rx = slideAlong(player.x, player.y, player.vx, w, h); player.x = rx.x; player.vx = 0;
  var ry = slideAlong(player.x, player.y, player.vy, w, h); player.y = ry.y;
  if (ry.blocked && player.vy > 0) player.onGround = true; else { player.onGround = false; }

  // jump & settle on ground
  if (player.onGround) {
    if (playerJumpPressed) { player.vy = -9.6; player.onGround = false; playerJumpPressed = false; }
    else player.vy = 0;
  } else if (!player.dead && !jumpHeld && player.vy < 0) { player.vy *= 0.4; }

  // world bounds
  player.x = Math.max(0, Math.min(player.x, (LEVEL_W - 1) * T));
  player.invuln = Math.max(0, player.invuln - 1);
}


/* ---- solids --------------------------------------------------------- */
function solidAt(x, y, w, h) {
  var cl = Math.floor(x / T), cr = Math.floor((x + w - 1) / T);
  var ct = Math.floor(y / T), cb = Math.floor((y + h - 1) / T);
  for (var r = ct; r <= cb; r++) for (var c = cl; c <= cr; c++) if (isSolid(r, c)) return isSolid(r, c);
  return 0;
}
function slideAlong(px, py, d, w, h) {
  var s = Math.sign(d); if (s === 0) return { x: px, y: py, blocked: false };
  var steps = Math.min(Math.abs(d), 9);
  for (var k = 1; k <= steps; k++) if (solidAt(px + s * k, py, w, h)) { px += s * (k - 1); return { x: px, y: py, blocked: true }; }
  return { x: px + s * steps, y: py, blocked: false };
}


/* ---- input ---------------------------------------------------------- */
var keys = {};
var playerJumpPressed = false;
document.addEventListener('keydown', function (e) {
  var k = e.key.toLowerCase();
  keys[k] = true;
  if (k === ' ' || k === 'arrowup' || k === 'w') {
    playerJumpPressed = true;   // one-shot edge each frame while held in air
    if (game.mode !== 'play') startGame();
  }
  if (k === 'm') toggleMusic();
  if (k === 'p') { if (game.mode === 'play') game.mode = 'pause'; else if (game.mode === 'pause') game.mode = 'play'; }
});
document.addEventListener('keyup', function (e) { keys[e.key.toLowerCase()] = false; });
