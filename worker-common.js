// Logique commune aux Workers proxy EPG.
//
// Deux sources, dans cet ordre :
//   1. le bucket R2 (dans le reseau Cloudflare, pas de saut externe)
//   2. la Release GitHub, en repli
//
// Le repli existe pour que la bascule vers R2 se fasse sans coupure : tant
// qu'il est la, un bucket vide ou une panne R2 sont invisibles pour le client.
//
// Seuls les .gz sont stockes dans R2 : 119 Mo au lieu de 1,07 Go, et le
// workflow n'a qu'un neuvieme a televerser a chaque build. Les clients qui ne
// supportent pas gzip sont servis par decompression a la volee.

const GITHUB_BASE = "https://github.com/IPTV-premium/epg-multi-builder/releases/download/latest";

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
    "Access-Control-Allow-Headers": "*",
    "Access-Control-Max-Age": "86400",
  };
}

function plain(body, status) {
  return new Response(body, {
    status,
    headers: { "Content-Type": "text/plain; charset=utf-8", ...corsHeaders() },
  });
}

// Le .gz, depuis R2 si possible. Renvoie {body, size, source} ou null.
async function readGz(env, objectKey) {
  if (env.EPG_BUCKET) {
    try {
      const obj = await env.EPG_BUCKET.get(objectKey);
      if (obj) return { body: obj.body, size: obj.size, source: "r2" };
    } catch {
      // Bucket injoignable : on tombe sur GitHub plutot que d'echouer.
    }
  }
  const resp = await fetch(`${GITHUB_BASE}/${objectKey}`, {
    headers: { "User-Agent": "epg-proxy/2.0" },
    redirect: "follow",
    cf: { cacheTtl: 3600, cacheEverything: true },
  });
  if (!resp.ok) return null;
  const len = resp.headers.get("content-length");
  return { body: resp.body, size: len ? Number(len) : null, source: "github" };
}

export function createWorker({ objectKey, label }) {
  return {
    async fetch(req, env) {
      const url = new URL(req.url);
      const path = url.pathname.replace(/^\/+/, "").replace(/\/+$/, "");

      if (req.method === "OPTIONS") {
        return new Response(null, { status: 204, headers: corsHeaders() });
      }

      const wantsBinaryGz =
        path === "" || path === "gz" || path === "xmltv" ||
        /\.gz$/.test(path) || /\.tgz$/.test(path) || /\.xmltv\.gz$/.test(path);
      const wantsPlain = /\.xml$/.test(path) || /\.xmltv$/.test(path) || /\.txt$/.test(path);

      if (!wantsBinaryGz && !wantsPlain) {
        return plain(
          `${label} — extensions acceptees :\n` +
          "  Gzip binaire :  /*.gz, /*.xml.gz, /*.xmltv.gz, /*.tgz\n" +
          "  XML plain    :  /*.xml, /*.xmltv, /*.txt\n" +
          "Exemples :\n" +
          `  ${url.origin}/1.gz\n` +
          `  ${url.origin}/1.xml\n` +
          `  ${url.origin}/epg.xmltv\n` +
          `  ${url.origin}/guide.xml.gz\n`,
          404
        );
      }

      const src = await readGz(env, objectKey);
      if (!src) return plain("Upstream unavailable", 502);

      const headers = new Headers(corsHeaders());
      headers.set("Cache-Control", "public, max-age=3600, s-maxage=3600");
      headers.set("X-EPG-Source", src.source);

      if (wantsBinaryGz) {
        headers.set("Content-Type", "application/gzip");
        if (src.size != null) headers.set("Content-Length", String(src.size));
        return new Response(src.body, { status: 200, headers });
      }

      // Chemin XML : on decompresse TOUJOURS.
      //
      // La version precedente regardait l'Accept-Encoding du client pour lui
      // renvoyer les octets gzip tels quels avec Content-Encoding: gzip. Ca ne
      // marchait jamais : Cloudflare presente "Accept-Encoding: gzip" au Worker
      // quoi qu'ait envoye le client, puis retire l'en-tete en sortie. Tout
      // client demandant un .xml recevait donc du gzip binaire etiquete XML,
      // impossible a parser.
      //
      // Cloudflare recompresse lui-meme sur le fil pour les clients qui le
      // supportent, donc on ne perd rien en transfert. Taille finale inconnue :
      // pas de Content-Length, la reponse part en chunked.
      headers.set("Content-Type", "application/xml; charset=utf-8");
      return new Response(src.body.pipeThrough(new DecompressionStream("gzip")), {
        status: 200,
        headers,
      });
    },
  };
}
