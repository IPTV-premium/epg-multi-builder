// Logique commune aux Workers proxy EPG.
//
// Source unique : le bucket R2 `epg-artifacts`, alimente a chaque build par le
// workflow de ce depot. Il y a eu un repli vers la Release GitHub pendant la
// bascule ; il a ete retire quand le depot est passe en prive, ses Releases
// n'etant plus telechargeables sans authentification. Un repli qui renvoie 404
// est pire qu'aucun repli : il fait croire a un filet qui n'existe pas.
//
// Les Releases restent publiees et servent d'archive : en cas de perte du
// bucket, elles permettent de le repeupler a la main.
//
// Seuls les .gz sont stockes : 119 Mo au lieu de 1,07 Go, et le workflow n'a
// qu'un neuvieme a televerser a chaque build. Les .xml sont produits par
// decompression a la volee.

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

// Le .gz depuis R2. Renvoie {body, size} ou null.
async function readGz(env, objectKey) {
  if (!env.EPG_BUCKET) return null;
  try {
    const obj = await env.EPG_BUCKET.get(objectKey);
    return obj ? { body: obj.body, size: obj.size } : null;
  } catch {
    return null;
  }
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
      headers.set("X-EPG-Source", "r2");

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
