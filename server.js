/*
  server.js
  Servidor del "Sistema de Mantenimiento Remoto".
  - Sin dependencias externas (solo Node.js puro): así el despliegue es
    tan simple como "tener Node.js instalado y correr este archivo".
  - Sirve la web (login + panel) y la API que usan tanto el navegador/celular
    como los Agentes que corren en cada PC/servidor.
  - Almacenamiento: usa Upstash Redis (base de datos gratuita en internet)
    si está configurado, o archivos locales si no — así nunca dejas de
    poder probarlo en tu PC, pero en producción (Render) los datos no se
    pierden al reiniciar.

  Cómo correrlo:  node server.js
  Puerto por defecto: 4000 (cámbialo con la variable de entorno PORT)
*/

const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const url = require('url');

// -----------------------------------------------------------------------
// Cargar config.env (si existe) — así no hay que escribir la API key cada
// vez a mano en PowerShell. Formato simple: una línea por variable,
// CLAVE=valor. Las variables de entorno del sistema (ej. las de Render)
// siempre tienen prioridad sobre este archivo.
// -----------------------------------------------------------------------
function cargarConfigEnv() {
    const rutaEnv = path.join(__dirname, 'config.env');
    if (!fs.existsSync(rutaEnv)) return;
    const contenido = fs.readFileSync(rutaEnv, 'utf8');
    contenido.split('\n').forEach(linea => {
        const limpia = linea.trim();
        if (!limpia || limpia.startsWith('#')) return;
        const idx = limpia.indexOf('=');
        if (idx === -1) return;
        const clave = limpia.slice(0, idx).trim();
        const valor = limpia.slice(idx + 1).trim();
        if (clave && !(clave in process.env)) {
            process.env[clave] = valor;
        }
    });
}
cargarConfigEnv();

const PORT = process.env.PORT || 4000;
const DATA_DIR = path.join(__dirname, 'data');
const PUBLIC_DIR = path.join(__dirname, 'public');
const USERS_FILE = path.join(DATA_DIR, 'users.json');
const PCS_FILE = path.join(DATA_DIR, 'pcs.json');
const CONFIG_FILE = path.join(DATA_DIR, 'config.json');

// La API key de Gemini se configura como variable de entorno en el servidor
// (en Render: Settings -> Environment -> GEMINI_API_KEY), NO se guarda en
// ningún archivo del proyecto ni se pide a cada PC por separado.
const GEMINI_API_KEY = process.env.GEMINI_API_KEY || '';
// Orden por VELOCIDAD primero (el "lite" es el más rápido de Google, de
// sobra para sugerir un comando) — solo si falla se prueba uno más grande.
const MODELOS_GEMINI = ['gemini-3.5-flash-lite', 'gemini-flash-latest', 'gemini-3.6-flash'];

// Groq (opcional): motor de texto alternativo, mucho más rápido que Gemini
// para preguntas simples. Si configuras GROQ_API_KEY, se prueba PRIMERO
// para las preguntas de texto del Asistente IA; si no está configurada, o
// falla, se usa Gemini normalmente. Para fotos siempre se usa Gemini (Groq
// no soporta bien imágenes en su nivel gratuito).
const GROQ_API_KEY = process.env.GROQ_API_KEY || '';
const MODELO_GROQ = 'llama-3.1-8b-instant';

// ---------------------------------------------------------------------------
// Almacenamiento: Upstash Redis (si está configurado) o archivos locales.
// Upstash es una base de datos gratuita en internet, así los datos no se
// pierden si el servidor se reinicia (ej. en Render). Se activa sola en
// cuanto configuras UPSTASH_REDIS_REST_URL y UPSTASH_REDIS_REST_TOKEN.
// ---------------------------------------------------------------------------
const USANDO_UPSTASH = !!(process.env.UPSTASH_REDIS_REST_URL && process.env.UPSTASH_REDIS_REST_TOKEN);

async function redisCommand(args) {
    const resp = await fetch(process.env.UPSTASH_REDIS_REST_URL, {
        method: 'POST',
        headers: {
            'Authorization': `Bearer ${process.env.UPSTASH_REDIS_REST_TOKEN}`,
            'Content-Type': 'application/json'
        },
        body: JSON.stringify(args)
    });
    const data = await resp.json();
    if (data.error) throw new Error('Upstash: ' + data.error);
    return data.result;
}

const CLAVES = {
    config: { redis: 'mantenimiento:config', archivo: CONFIG_FILE },
    users:  { redis: 'mantenimiento:users',  archivo: USERS_FILE },
    pcs:    { redis: 'mantenimiento:pcs',    archivo: PCS_FILE }
};

async function leerDatos(nombre) {
    const c = CLAVES[nombre];
    if (USANDO_UPSTASH) {
        const val = await redisCommand(['GET', c.redis]);
        if (!val) return null;
        try {
            return JSON.parse(val);
        } catch (e) {
            console.warn(`Aviso: el dato "${nombre}" guardado en Upstash está dañado, se va a regenerar.`);
            return null;
        }
    }
    if (!fs.existsSync(c.archivo)) return null;
    const contenido = fs.readFileSync(c.archivo, 'utf8');
    if (!contenido || !contenido.trim()) return null; // archivo vacío = como si no existiera
    try {
        return JSON.parse(contenido);
    } catch (e) {
        console.warn(`Aviso: el archivo "${c.archivo}" está dañado (quedó a medio guardar), se va a regenerar.`);
        return null;
    }
}

async function guardarDatos(nombre, datos) {
    const c = CLAVES[nombre];
    if (USANDO_UPSTASH) {
        await redisCommand(['SET', c.redis, JSON.stringify(datos)]);
        return;
    }
    if (!fs.existsSync(DATA_DIR)) fs.mkdirSync(DATA_DIR, { recursive: true });
    // Escritura "a prueba de apagones": primero se escribe todo en un archivo
    // temporal, y solo al final se reemplaza el archivo real. Si el programa
    // se cierra a la mitad, el archivo real nunca queda a medio escribir.
    const rutaTemporal = c.archivo + '.tmp';
    fs.writeFileSync(rutaTemporal, JSON.stringify(datos, null, 2));
    fs.renameSync(rutaTemporal, c.archivo);
}

async function asegurarDatosIniciales() {
    let config = await leerDatos('config');
    if (!config) {
        // Clave de inscripción: los Agentes deben conocerla para poder
        // registrarse como una PC nueva. Evita que cualquiera en internet
        // pueda "inventar" una PC conectada a tu panel.
        const enrollKey = crypto.randomBytes(12).toString('hex');
        config = { enrollKey };
        await guardarDatos('config', config);
        console.log('');
        console.log('=== CLAVE DE INSCRIPCIÓN GENERADA (guárdala) ===');
        console.log(enrollKey);
        console.log('La vas a necesitar al configurar cada Agente.');
        console.log('==================================================');
        console.log('');
    }

    let users = await leerDatos('users');
    if (!users) {
        const salt = crypto.randomBytes(16).toString('hex');
        const hash = crypto.scryptSync('admin123', salt, 64).toString('hex');
        users = [{ username: 'admin', salt, hash }];
        await guardarDatos('users', users);
        console.log('=== USUARIO INICIAL CREADO ===');
        console.log('Usuario: admin');
        console.log('Contraseña: admin123   (¡cámbiala después con /api/change-password!)');
        console.log('================================');
    }

    let pcs = await leerDatos('pcs');
    if (!pcs) {
        pcs = { pcs: {} };
        await guardarDatos('pcs', pcs);
    }

    console.log(USANDO_UPSTASH
        ? 'Almacenamiento: Upstash Redis (los datos NO se pierden al reiniciar).'
        : 'Almacenamiento: archivos locales en /data (para producción real, configura Upstash).');
}

// ---------------------------------------------------------------------------
// Autenticación de usuarios (login web) — tokens de sesión en memoria
// ---------------------------------------------------------------------------
const sesiones = new Map(); // token -> { username, creadoEn }
const SESSION_TTL_MS = 12 * 60 * 60 * 1000; // 12 horas

function crearSesion(username) {
    const token = crypto.randomBytes(24).toString('hex');
    sesiones.set(token, { username, creadoEn: Date.now() });
    return token;
}
function validarSesion(token) {
    const s = sesiones.get(token);
    if (!s) return null;
    if (Date.now() - s.creadoEn > SESSION_TTL_MS) {
        sesiones.delete(token);
        return null;
    }
    return s;
}

async function verificarPassword(username, password) {
    const users = await leerDatos('users');
    const u = users.find(x => x.username === username);
    if (!u) return false;
    const hashIntento = crypto.scryptSync(password, u.salt, 64).toString('hex');
    return crypto.timingSafeEqual(Buffer.from(hashIntento, 'hex'), Buffer.from(u.hash, 'hex'));
}

// ---------------------------------------------------------------------------
// Asistente IA — corre aquí en el servidor, así la API key se configura UNA
// sola vez y todas las PCs conectadas la aprovechan.
//   - Preguntas de TEXTO: Groq primero (si está configurado, mucho más
//     rápido), Gemini como respaldo.
//   - Preguntas con FOTO: siempre Gemini (es el que sabe "ver" imágenes).
// ---------------------------------------------------------------------------
function construirPromptComando(pregunta) {
    return `Eres un asistente experto en Windows y PowerShell que ayuda a personas sin conocimientos técnicos.
El usuario describe un problema o necesidad de computación en lenguaje simple.
Responde EXCLUSIVAMENTE con un objeto JSON válido, sin texto adicional, sin comillas de bloque de código, con esta forma exacta:
{"comando": "el comando de PowerShell exacto a ejecutar, en una sola línea", "explicacion": "explicación breve en español simple de qué hace y por qué ayuda", "riesgo": "bajo, medio o alto"}
Si la solicitud no tiene relación con computación/informática, o pide algo peligroso, destructivo o ilegal (borrar datos de otras personas, desactivar seguridad del sistema, crear virus, etc.), responde con:
{"comando": "", "explicacion": "explicación de por qué no se puede ayudar con esto", "riesgo": "alto"}

Pregunta del usuario: ${pregunta}`;
}

function extraerJson(texto) {
    const limpio = texto.replace(/```json/g, '').replace(/```/g, '').trim();
    return JSON.parse(limpio);
}

async function preguntarleAGroq(pregunta) {
    if (!GROQ_API_KEY) throw new Error('Groq no está configurado.');

    const resp = await fetch('https://api.groq.com/openai/v1/chat/completions', {
        method: 'POST',
        headers: {
            'Authorization': `Bearer ${GROQ_API_KEY}`,
            'Content-Type': 'application/json'
        },
        body: JSON.stringify({
            model: MODELO_GROQ,
            messages: [{ role: 'user', content: construirPromptComando(pregunta) }],
            response_format: { type: 'json_object' },
            temperature: 0.3
        })
    });
    const data = await resp.json();
    if (!resp.ok) {
        throw new Error((data.error && data.error.message) || `Error HTTP ${resp.status} (Groq)`);
    }
    return extraerJson(data.choices[0].message.content);
}

async function preguntarleAGemini(pregunta) {
    if (!GEMINI_API_KEY) {
        throw new Error('El servidor no tiene configurada la variable de entorno GEMINI_API_KEY.');
    }
    const promptSistema = construirPromptComando(pregunta);

    let ultimoError = null;
    for (const modelo of MODELOS_GEMINI) {
        try {
            const resp = await fetch(
                `https://generativelanguage.googleapis.com/v1beta/models/${modelo}:generateContent?key=${GEMINI_API_KEY}`,
                {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ contents: [{ parts: [{ text: promptSistema }] }] })
                }
            );
            const data = await resp.json();
            if (!resp.ok) {
                ultimoError = new Error((data.error && data.error.message) || `Error HTTP ${resp.status}`);
                continue;
            }
            const textoIA = data.candidates[0].content.parts[0].text;
            return extraerJson(textoIA);
        } catch (err) {
            ultimoError = err;
        }
    }
    throw ultimoError || new Error('No se pudo consultar a ningún modelo de Gemini.');
}

// Orquestador: decide qué motor usar para una pregunta de TEXTO.
async function preguntarTextoIA(pregunta) {
    if (GROQ_API_KEY) {
        try {
            return await preguntarleAGroq(pregunta);
        } catch (err) {
            console.warn('Groq falló, usando Gemini como respaldo:', err.message);
        }
    }
    return await preguntarleAGemini(pregunta);
}

// Diagnóstico con FOTO: siempre usa Gemini (necesita "ver" la imagen).
async function diagnosticarFotoConGemini(base64Imagen, mimeType, contexto) {
    if (!GEMINI_API_KEY) {
        throw new Error('El servidor no tiene configurada la variable de entorno GEMINI_API_KEY.');
    }

    const promptFoto = `Eres un técnico experto en computadoras, laptops, impresoras y celulares, que ayuda a personas sin conocimientos técnicos a entender qué problema muestra una foto.
Analiza la imagen adjunta (puede ser una pantalla con un error, un componente físico dañado, una luz parpadeando, una grieta, un mensaje en pantalla, etc.).
${contexto ? `Contexto adicional que dio el usuario: ${contexto}` : ''}
Responde EXCLUSIVAMENTE con un objeto JSON válido, sin texto adicional, sin comillas de bloque de código, con esta forma exacta:
{"diagnostico": "qué ves exactamente en la imagen y qué problema indica, en español simple, 2-4 oraciones", "riesgo": "bajo, medio o alto", "comando": "si hay un comando de PowerShell que ayude a diagnosticar o solucionar esto desde una PC Windows conectada, ponlo aquí en una sola línea; si no aplica (ej. es un celular, o es un daño físico), deja este campo vacío"}`;

    const body = {
        contents: [{
            parts: [
                { text: promptFoto },
                { inline_data: { mime_type: mimeType, data: base64Imagen } }
            ]
        }]
    };

    let ultimoError = null;
    for (const modelo of MODELOS_GEMINI) {
        try {
            const resp = await fetch(
                `https://generativelanguage.googleapis.com/v1beta/models/${modelo}:generateContent?key=${GEMINI_API_KEY}`,
                {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify(body)
                }
            );
            const data = await resp.json();
            if (!resp.ok) {
                ultimoError = new Error((data.error && data.error.message) || `Error HTTP ${resp.status}`);
                continue;
            }
            const textoIA = data.candidates[0].content.parts[0].text;
            return extraerJson(textoIA);
        } catch (err) {
            ultimoError = err;
        }
    }
    throw ultimoError || new Error('No se pudo analizar la imagen con ningún modelo de Gemini.');
}

// ---------------------------------------------------------------------------
// Utilidades HTTP
// ---------------------------------------------------------------------------
function leerCuerpoJson(req) {
    return new Promise((resolve, reject) => {
        let body = '';
        req.on('data', chunk => {
            body += chunk;
            if (body.length > 12 * 1024 * 1024) req.destroy(); // límite 12MB (para fotos)
        });
        req.on('end', () => {
            if (!body) return resolve({});
            try { resolve(JSON.parse(body)); } catch (e) { reject(e); }
        });
        req.on('error', reject);
    });
}

function enviarJson(res, status, obj) {
    const texto = JSON.stringify(obj);
    res.writeHead(status, {
        'Content-Type': 'application/json; charset=utf-8',
        'Content-Length': Buffer.byteLength(texto)
    });
    res.end(texto);
}

function obtenerTokenUsuario(req) {
    const auth = req.headers['authorization'] || '';
    const match = auth.match(/^Bearer (.+)$/);
    return match ? match[1] : null;
}

const MIME = {
    '.html': 'text/html; charset=utf-8',
    '.js': 'application/javascript; charset=utf-8',
    '.css': 'text/css; charset=utf-8',
    '.json': 'application/json; charset=utf-8',
    '.svg': 'image/svg+xml'
};

function servirArchivoEstatico(req, res, pathname) {
    let rutaRelativa = pathname === '/' ? '/index.html' : pathname;
    const rutaCompleta = path.normalize(path.join(PUBLIC_DIR, rutaRelativa));
    if (!rutaCompleta.startsWith(PUBLIC_DIR)) {
        res.writeHead(403); res.end('Prohibido'); return;
    }
    fs.readFile(rutaCompleta, (err, data) => {
        if (err) { res.writeHead(404); res.end('No encontrado'); return; }
        const ext = path.extname(rutaCompleta);
        res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
        res.end(data);
    });
}

// ---------------------------------------------------------------------------
// Lógica de PCs / comandos
// ---------------------------------------------------------------------------
function pcEstaEnLinea(pc) {
    if (!pc.lastSeen) return false;
    return (Date.now() - pc.lastSeen) < 15000; // 15s sin avisar = offline
}

function hashToken(token) {
    return crypto.createHash('sha256').update(token).digest('hex');
}

// ---------------------------------------------------------------------------
// Servidor HTTP
// ---------------------------------------------------------------------------
const server = http.createServer(async (req, res) => {
    const parsed = url.parse(req.url, true);
    const pathname = parsed.pathname;

    try {
        // ---------------- LOGIN ----------------
        if (pathname === '/api/login' && req.method === 'POST') {
            const { username, password } = await leerCuerpoJson(req);
            if (!username || !password || !(await verificarPassword(username, password))) {
                return enviarJson(res, 401, { error: 'Usuario o contraseña incorrectos' });
            }
            const token = crearSesion(username);
            return enviarJson(res, 200, { token, username });
        }

        if (pathname === '/api/change-password' && req.method === 'POST') {
            const token = obtenerTokenUsuario(req);
            const sesion = validarSesion(token);
            if (!sesion) return enviarJson(res, 401, { error: 'No autorizado' });
            const { passwordActual, passwordNueva } = await leerCuerpoJson(req);
            if (!(await verificarPassword(sesion.username, passwordActual))) {
                return enviarJson(res, 400, { error: 'La contraseña actual no es correcta' });
            }
            if (!passwordNueva || passwordNueva.length < 6) {
                return enviarJson(res, 400, { error: 'La nueva contraseña debe tener al menos 6 caracteres' });
            }
            const users = await leerDatos('users');
            const u = users.find(x => x.username === sesion.username);
            const salt = crypto.randomBytes(16).toString('hex');
            u.salt = salt;
            u.hash = crypto.scryptSync(passwordNueva, salt, 64).toString('hex');
            await guardarDatos('users', users);
            return enviarJson(res, 200, { ok: true });
        }

        // ------------- Asistente IA (texto) -------------
        if (pathname === '/api/ia/preguntar' && req.method === 'POST') {
            const token = obtenerTokenUsuario(req);
            const sesion = validarSesion(token);
            if (!sesion) return enviarJson(res, 401, { error: 'No autorizado, inicia sesión de nuevo' });

            const { pregunta } = await leerCuerpoJson(req);
            if (!pregunta || !pregunta.trim()) {
                return enviarJson(res, 400, { error: 'Escribe una pregunta' });
            }
            try {
                const resultado = await preguntarTextoIA(pregunta.trim());
                return enviarJson(res, 200, resultado);
            } catch (err) {
                return enviarJson(res, 500, { error: err.message });
            }
        }

        // ------------- Asistente IA (diagnóstico con foto) -------------
        if (pathname === '/api/ia/diagnosticar-foto' && req.method === 'POST') {
            const token = obtenerTokenUsuario(req);
            const sesion = validarSesion(token);
            if (!sesion) return enviarJson(res, 401, { error: 'No autorizado, inicia sesión de nuevo' });

            const { imagenBase64, mimeType, contexto } = await leerCuerpoJson(req);
            if (!imagenBase64 || !mimeType) {
                return enviarJson(res, 400, { error: 'Falta la imagen a analizar' });
            }
            try {
                const resultado = await diagnosticarFotoConGemini(imagenBase64, mimeType, contexto || '');
                return enviarJson(res, 200, resultado);
            } catch (err) {
                return enviarJson(res, 500, { error: err.message });
            }
        }

        // ------------- API protegida por sesión (usuario web) -------------
        if (pathname.startsWith('/api/pcs')) {
            const token = obtenerTokenUsuario(req);
            const sesion = validarSesion(token);
            if (!sesion) return enviarJson(res, 401, { error: 'No autorizado, inicia sesión de nuevo' });

            const data = await leerDatos('pcs');

            // GET /api/pcs -> listar PCs
            if (pathname === '/api/pcs' && req.method === 'GET') {
                const lista = Object.entries(data.pcs).map(([id, pc]) => ({
                    id,
                    name: pc.name,
                    online: pcEstaEnLinea(pc),
                    lastSeen: pc.lastSeen || null,
                    commandStatus: pc.commandStatus || 'idle',
                    lastCommandType: pc.lastCommandType || null
                }));
                return enviarJson(res, 200, { pcs: lista });
            }

            const partes = pathname.split('/').filter(Boolean); // ['api','pcs',':id',...]
            const pcId = partes[2];

            if (pcId && !data.pcs[pcId]) {
                return enviarJson(res, 404, { error: 'Esa PC no existe' });
            }

            // POST /api/pcs/:id/command -> enviar un comando
            if (partes[3] === 'command' && req.method === 'POST') {
                const { type, payload } = await leerCuerpoJson(req);
                const comandosValidos = ['diagnostico_pc', 'componentes_pc', 'mantenimiento_pc', 'identificar_impresora', 'comando_ia'];
                if (!comandosValidos.includes(type)) {
                    return enviarJson(res, 400, { error: 'Tipo de comando desconocido' });
                }
                if (type === 'comando_ia' && (!payload || !payload.trim())) {
                    return enviarJson(res, 400, { error: 'Falta el comando a ejecutar' });
                }
                const commandId = crypto.randomBytes(8).toString('hex');
                data.pcs[pcId].pendingCommand = { id: commandId, type, payload: payload || null, createdAt: Date.now() };
                data.pcs[pcId].commandStatus = 'queued';
                data.pcs[pcId].lastCommandType = type;
                data.pcs[pcId].lastResult = null;
                await guardarDatos('pcs', data);
                return enviarJson(res, 200, { commandId });
            }

            // GET /api/pcs/:id/status -> estado del comando actual + resultado si ya está listo
            if (partes[3] === 'status' && req.method === 'GET') {
                const pc = data.pcs[pcId];
                return enviarJson(res, 200, {
                    online: pcEstaEnLinea(pc),
                    commandStatus: pc.commandStatus || 'idle',
                    lastCommandType: pc.lastCommandType || null,
                    lastResult: pc.lastResult || null
                });
            }
        }

        // ------------- API de los Agentes (autenticación propia por PC) -------------
        if (pathname === '/api/agent/register' && req.method === 'POST') {
            const { pcName, enrollKey } = await leerCuerpoJson(req);
            const config = await leerDatos('config');
            if (enrollKey !== config.enrollKey) {
                return enviarJson(res, 401, { error: 'Clave de inscripción incorrecta' });
            }
            if (!pcName) return enviarJson(res, 400, { error: 'Falta el nombre de la PC' });

            const data = await leerDatos('pcs');
            const pcId = crypto.randomBytes(6).toString('hex');
            const agentToken = crypto.randomBytes(24).toString('hex');
            data.pcs[pcId] = {
                name: pcName,
                agentTokenHash: hashToken(agentToken),
                lastSeen: Date.now(),
                commandStatus: 'idle',
                pendingCommand: null,
                lastResult: null,
                lastCommandType: null
            };
            await guardarDatos('pcs', data);
            return enviarJson(res, 200, { pcId, agentToken });
        }

        if (pathname === '/api/agent/poll' && req.method === 'POST') {
            const { pcId, agentToken } = await leerCuerpoJson(req);
            const data = await leerDatos('pcs');
            const pc = data.pcs[pcId];
            if (!pc || pc.agentTokenHash !== hashToken(agentToken || '')) {
                return enviarJson(res, 401, { error: 'Agente no autorizado' });
            }
            pc.lastSeen = Date.now();

            let comandoAEnviar = null;
            if (pc.pendingCommand) {
                comandoAEnviar = pc.pendingCommand;
                pc.pendingCommand = null;
                pc.commandStatus = 'running';
            }
            await guardarDatos('pcs', data);
            return enviarJson(res, 200, { command: comandoAEnviar });
        }

        if (pathname === '/api/agent/result' && req.method === 'POST') {
            const { pcId, agentToken, commandId, output, status } = await leerCuerpoJson(req);
            const data = await leerDatos('pcs');
            const pc = data.pcs[pcId];
            if (!pc || pc.agentTokenHash !== hashToken(agentToken || '')) {
                return enviarJson(res, 401, { error: 'Agente no autorizado' });
            }
            pc.lastSeen = Date.now();
            pc.commandStatus = 'done';
            pc.lastResult = { commandId, output, status, finishedAt: Date.now() };
            await guardarDatos('pcs', data);
            return enviarJson(res, 200, { ok: true });
        }

        // ------------- Archivos estáticos (la web) -------------
        if (req.method === 'GET') {
            return servirArchivoEstatico(req, res, pathname);
        }

        enviarJson(res, 404, { error: 'Ruta no encontrada' });
    } catch (err) {
        console.error('Error en la solicitud:', err);
        enviarJson(res, 500, { error: 'Error interno del servidor' });
    }
});

asegurarDatosIniciales().then(() => {
    server.listen(PORT, () => {
        console.log(`Servidor de Mantenimiento Remoto escuchando en el puerto ${PORT}`);
        console.log(`Abre http://localhost:${PORT} en el navegador de esta PC,`);
        console.log(`o http://<IP-de-esta-PC>:${PORT} desde el celular/otra compu en la misma red.`);
    });
}).catch(err => {
    console.error('No se pudo inicializar el almacenamiento:', err.message);
    process.exit(1);
});
