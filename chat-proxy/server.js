import 'dotenv/config';
import express from 'express';
import multer from 'multer';
import path from 'path';
import { fileURLToPath } from 'url';
import fetch from 'node-fetch';
import cors from 'cors';
import fs from 'fs';

const app = express();

/* =========================
   CORS y body parsing
   ========================= */
app.use(cors({
    origin: '*',
    methods: ['GET', 'POST', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization'],
}));
app.options('*', cors());
app.use(express.json({ limit: '5mb' }));

/* =========================
   Paths y almacenamiento
   ========================= */
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const uploadsDir = path.join(__dirname, 'uploads');
if (!fs.existsSync(uploadsDir)) {
    fs.mkdirSync(uploadsDir, { recursive: true });
}

const storage = multer.diskStorage({
    destination: function (req, file, cb) { cb(null, uploadsDir); },
    filename: function (req, file, cb) { cb(null, `${Date.now()}-${file.originalname}`); }
});

const upload = multer({
    storage,
    limits: {
        fileSize: 50 * 1024 * 1024, // 50 MB
        files: 8,
    },
});

/* =========================
   Static de uploads
   ========================= */
app.use('/uploads', express.static(uploadsDir, {
    maxAge: 0,
    etag: true,
}));

/* =========================
   Healthcheck
   ========================= */
app.get('/health', (req, res) => {
    res.status(200).json({ ok: true, time: new Date().toISOString() });
});

/* =========================
   Variables de entorno
   ========================= */
// Recomendado para ti:
// CHAT_GPT_API_URL=https://api.openai.com/v1/chat/completions
// CHAT_GPT_API_KEY=or-xxxxx
// CHAT_GPT_MODEL=openai/gpt-4o-mini  (o el modelo que quieras usar)
const CHAT_GPT_API_URL = process.env.CHAT_GPT_API_URL || 'https://api.openai.com/v1/chat/completions';
const CHAT_GPT_API_KEY = process.env.CHAT_GPT_API_KEY;
const FETCH_TIMEOUT_MS = parseInt(process.env.FETCH_TIMEOUT_MS || '70000', 10);
const CHAT_GPT_MODEL = process.env.CHAT_GPT_MODEL || 'openai/gpt-4o-mini';
function buildUpstreamHeaders() {
    return {
        'Content-Type': 'application/json',
        'Authorization': `Bearer ${CHAT_GPT_API_KEY}`,
    };
}
/* =========================
   Helpers de red: timeout + retry
   ========================= */

async function fetchWithTimeout(url, options = {}, timeoutMs = FETCH_TIMEOUT_MS) {
    const ctrl = new AbortController();
    const id = setTimeout(() => ctrl.abort(), timeoutMs);

    try {
        return await fetch(url, { ...options, signal: ctrl.signal });
    } finally {
        clearTimeout(id);
    }
}

/**
 * Reintenta la peticiÃ³n varias veces para evitar fallos puntuales de red.
 */
async function fetchJsonWithRetry(url, options = {}, retries = 2, timeoutMs = FETCH_TIMEOUT_MS) {
    let lastErr;
    for (let i = 0; i <= retries; i++) {
        try {
            const res = await fetchWithTimeout(url, options, timeoutMs);
            return res;
        } catch (err) {
            lastErr = err;
            // si es el Ãºltimo intento, lanza el error
            if (i === retries) throw err;
        }
    }
    throw lastErr;
}

/* =========================
   Generar actividades
   ========================= */

function ensureMinActivities(obj, { title, intensidad, minActivities }) {
    if (!obj || !Array.isArray(obj.activities)) return obj;
    let acts = obj.activities.filter(a => a && typeof a === 'object');

    // Normaliza campos mÃ­nimos
    acts = acts.map((a, i) => {
        const qs = Array.isArray(a.questions) ? a.questions : [];
        return {
            id: a.id || `act-${i + 1}`,
            index: i + 1,
            title: a.title || `${title} â€“ Actividad ${i + 1}`,
            intensity: a.intensity || intensidad,
            lockNextUntilCompleted: true,
            canvas: a.canvas || { instructions: 'Sigue las instrucciones de esta actividad.' },
            questions: qs.length > 0 ? qs : [{
                question: 'Escribe una respuesta breve relacionada con el tema.',
                type: 'text',
                placeholder: 'Tu respuestaâ€¦',
                acceptable_answers: ['ok'],
                explanation: 'Respuesta libre.',
            }],
            passingCriteria: a.passingCriteria || { mustAnswerAll: true },
        };
    });

    // Si vino 1 sola con muchas preguntas â†’ dividir en varias partes
    const min = minActivities;
    if (acts.length < min && acts.length >= 1) {
        const src = acts[0];
        const qs = Array.isArray(src.questions) ? src.questions.slice() : [];
        if (qs.length > 0) {
            const chunks = Math.max(min, acts.length);
            const per = Math.max(1, Math.ceil(qs.length / chunks));
            const newActs = [];
            for (let i = 0; i < chunks; i++) {
                const slice = qs.slice(i * per, (i + 1) * per);
                if (slice.length === 0) continue;
                newActs.push({
                    id: `act-${i + 1}`,
                    index: i + 1,
                    title: `${src.title || title} â€“ Parte ${i + 1}`,
                    intensity: intensidad,
                    lockNextUntilCompleted: true,
                    canvas: src.canvas || { instructions: `ContinuaciÃ³n: parte ${i + 1}.` },
                    questions: slice,
                    passingCriteria: { mustAnswerAll: true },
                });
            }
            acts = newActs;
        }
    }

    // Si aÃºn faltan, clona como fallback
    while (acts.length < min && acts.length > 0) {
        const i = acts.length;
        const base = acts[Math.min(i - 1, 0)];
        acts.push({
            ...base,
            id: `act-${i + 1}`,
            index: i + 1,
            title: `${(base.title || title)} â€“ Extra ${i + 1}`,
        });
    }

    if (acts.length > min) {
        acts = acts.slice(0, min);
    }

    // Reindex por si acaso
    acts.forEach((a, i) => {
        a.index = i + 1;
        a.id = a.id || `act-${i + 1}`;
    });
    obj.activities = acts;
    return obj;
}

function tryParse(txt) {
    try { return JSON.parse(txt); }
    catch {
        const first = txt.indexOf('{');
        const last = txt.lastIndexOf('}');
        if (first !== -1 && last !== -1 && last > first) {
            try { return JSON.parse(txt.substring(first, last + 1)); } catch { }
        }
        return null;
    }
}

/* =========================
   Endpoint principal: /generate-code
   ========================= */

app.post('/generate-code', async (req, res) => {
    try {
        const {
            title = '',
            files = [],
            images = [],
            intensidad = 'media',
            temperature = 0.2,
        } = req.body ?? {};

        const minActivities =
            (intensidad === 'alta') ? 9 :
            (intensidad === 'media') ? 6 : 3;

        const filesSummary = (files || [])
            .map(f => `- ${f.name}${f.url ? ` (url: ${f.url})` : ''}${f.text ? ` (texto: ${String(f.text).substring(0, 120)})` : ''}`)
            .join('\n');

        const imagesSummary = (images || [])
            .map(i => `- ${i.name}${i.url ? ` (url: ${i.url})` : ''}${i.description ? ` (${i.description})` : ''}`)
            .join('\n');

        const prompt = `Eres un asistente experto en pedagogia y en generar actividades educativas.
Vas a crear ACTIVIDADES tipo "canvas" con evaluacion y avance secuencial, compatibles con una app movil (solo texto e imagenes).

Datos:
Titulo del tema: ${title}
Intensidad solicitada: ${intensidad}
Archivos o textos de apoyo:
${filesSummary || '- ninguno'}
Imagenes:
${imagesSummary || '- ninguna'}

Objetivo:
Genera EXACTAMENTE ${minActivities} actividades independientes (una por item). No mezcles varias actividades en un objeto.
El estudiante solo puede pasar a la siguiente si completa la actual.

JSON obligatorio:
{
  "activities": [
    {
      "id": "act-1",
      "index": 1,
      "title": "Titulo corto",
      "intensity": "baja|media|alta",
      "lockNextUntilCompleted": true,
      "canvas": {
        "instructions": "pasos claros",
        "hints": ["tip 1", "tip 2"],
        "drawSteps": ["paso 1", "paso 2"]
      },
      "questions": [
        {
          "question": "¿?",
          "type": "choice",
          "choices": ["A","B","C"],
          "correct_index": 1,
          "explanation": "retroalimentacion breve"
        }
      ],
      "passingCriteria": { "mustAnswerAll": true }
    }
  ]
}

Reglas:
1) RESPONDE SOLO con JSON valido (sin texto adicional).
2) Debe haber EXACTAMENTE ${minActivities} objetos en "activities".
3) Solo actividades basadas en texto/analisis. NUNCA pidas ver videos, escuchar audios, usar apps externas ni materiales fuera de esta lista.
4) TODAS las preguntas deben ser de seleccion multiple (type: "choice") con 3 a 5 opciones, "correct_index" numerico y "explanation" breve. Evita preguntas abiertas.
5) Ajusta la complejidad segun la intensidad: baja = conceptos basicos, media = aplicaciones intermedias, alta = analisis profundo.
6) Usa los archivos/imagenes de contexto si existen y escribe en espanol claro.`

        if (!CHAT_GPT_API_URL || !CHAT_GPT_API_KEY) {
            return res.status(500).json({ error: 'CHAT_GPT_API_URL o CHAT_GPT_API_KEY no configurados' });
        }

        // Detecta si el endpoint es estilo Chat (OpenAI / OpenRouter / similares)
        const isChatStyle = /\/chat\/completions/i.test(CHAT_GPT_API_URL);

        const body = isChatStyle
            ? {
                model: CHAT_GPT_MODEL,
                temperature,
                response_format: { type: 'json_object' },
                messages: [
                    { role: 'system', content: 'Eres un asistente experto en pedagogÃ­a. Responde SOLO con JSON vÃ¡lido.' },
                    { role: 'user', content: prompt },
                ],
            }
            : {
                prompt,
                temperature,
            };

        const callModel = async (reqBody) => {
            const response = await fetchJsonWithRetry(
                CHAT_GPT_API_URL,
                {
                    method: 'POST',
                    headers: buildUpstreamHeaders(),
                    body: JSON.stringify(reqBody),
                },
                2, // reintentos
                FETCH_TIMEOUT_MS
            );

            const text = await response.text();
            return {
                ok: response.ok,
                status: response.status,
                statusText: response.statusText,
                text,
                json: tryParse(text),
            };
        };

        let upstream = await callModel(body);

        const errorHintsResponseFormat = (payload) => {
            const parts = [
                typeof payload.json?.error?.message === 'string' ? payload.json.error.message : '',
                typeof payload.json?.message === 'string' ? payload.json.message : '',
                payload.text || '',
            ];
            const lower = parts.join(' ').toLowerCase();
            return lower.includes('response_format') ||
                lower.includes('json object') ||
                lower.includes('json_object') ||
                lower.includes('json schema') ||
                lower.includes('json_schema');
        };

        if (!upstream.ok && isChatStyle && body.response_format && errorHintsResponseFormat(upstream)) {
            console.warn('El modelo no soporta response_format, reintentando sin JSON enforcement');
            const fallbackBody = { ...body };
            delete fallbackBody.response_format;
            upstream = await callModel(fallbackBody);
        }

        if (!upstream.ok) {
            console.error('Upstream error', {
                status: upstream.status,
                statusText: upstream.statusText,
                body: upstream.text?.slice(0, 1200) ?? '[no body]',
            });
            const errPayload = upstream.json ??
                (upstream.text ? { error: upstream.text } : { error: upstream.statusText });
            return res.status(upstream.status).json(errPayload);
        }

        const j = upstream.json;
        let content =
            j?.choices?.[0]?.message?.content ??
            j?.choices?.[0]?.text ??
            j?.text ?? j?.code ??
            (typeof j === 'string' ? j : upstream.text);

        let parsed = tryParse(content);

        if (parsed?.activities) {
            parsed = ensureMinActivities(parsed, { title, intensidad, minActivities });
            return res.json(parsed);
        }
        if (Array.isArray(parsed)) {
            parsed = ensureMinActivities({ activities: parsed }, { title, intensidad, minActivities });
            return res.json(parsed);
        }

        // Fallback: texto crudo si no devolviÃ³ JSON
        return res.json({ text: content });
    } catch (err) {
        console.error('Error en /generate-code:', err);
        return res.status(500).json({ error: String(err) });
    }
});

/* =========================
   Uploads (files y file)
   ========================= */

app.post(
    '/upload',
    upload.fields([
        { name: 'files', maxCount: 8 },
        { name: 'file', maxCount: 1 },
    ]),
    (req, res) => {
        try {
            const filesA = (req.files?.files ?? []);
            const filesB = (req.files?.file ?? []);
            const all = [...filesA, ...filesB];

            const files = all.map(f => ({
                originalName: f.originalname,
                url: `/uploads/${path.basename(f.path)}`,
            }));

            return res.json({ files });
        } catch (err) {
            console.error('Upload error', err);
            return res.status(500).json({ error: String(err) });
        }
    }
);

/* =========================
   Limpieza automÃ¡tica (TTL 24h)
   ========================= */
const TTL_HOURS = 24;
setInterval(() => {
    try {
        const now = Date.now();
        const entries = fs.readdirSync(uploadsDir);
        for (const name of entries) {
            const fpath = path.join(uploadsDir, name);
            try {
                const stat = fs.statSync(fpath);
                const ageHours = (now - stat.mtimeMs) / (1000 * 60 * 60);
                if (ageHours > TTL_HOURS) {
                    fs.unlinkSync(fpath);
                }
            } catch (_) { }
        }
    } catch (e) {
        console.error('Error en limpieza de uploads:', e);
    }
}, 60 * 60 * 1000); // cada hora

/* =========================
   Inicio del servidor
   ========================= */
const PORT = process.env.PORT || 3000;
app.listen(PORT, () => {
    console.log(`âœ… Proxy listo en http://localhost:${PORT}`);
    console.log(`ðŸ“ Carpeta de uploads: ${uploadsDir}`);
});

