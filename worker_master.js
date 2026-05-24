// Cloudflare Worker pour le MASTER EPG (11 publics + payant)
// URL: https://x.xcube.workers.dev/1.gz  (ou tout path se terminant en .gz)

const ORIGIN = "https://github.com/IPTV-premium/epg-multi-builder/releases/download/latest";

function corsHeaders() {
  return {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
    "Access-Control-Allow-Headers": "*",
    "Access-Control-Max-Age": "86400",
  };
}

async function fetchUpstream(file) {
  return await fetch(`${ORIGIN}/${file}`, {
    headers: { "User-Agent": "epg-master-proxy/1.0" },
    redirect: "follow",
    cf: { cacheTtl: 3600, cacheEverything: true },
  });
}

export default {
  async fetch(req) {
    const url = new URL(req.url);
    const path = url.pathname.replace(/^\/+/, "").replace(/\/+$/, "");

    if (req.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders() });
    }

    // Toute URL finissant par .gz / .xml.gz / .xmltv.gz / .tar.gz / .tgz sert master_epg.xml.gz
    if (
      path === "" ||
      path === "gz" ||
      path === "xmltv" ||  // alias court
      /\.gz$/.test(path) ||
      /\.tgz$/.test(path) ||
      /\.xmltv\.gz$/.test(path)
    ) {
      const upstream = await fetchUpstream("master_epg.xml.gz");
      if (!upstream.ok) {
        return new Response(`Upstream ${upstream.status}`, {
          status: 502,
          headers: { "Content-Type": "text/plain; charset=utf-8", ...corsHeaders() },
        });
      }
      const headers = new Headers();
      headers.set("Content-Type", "application/gzip");
      headers.set("Cache-Control", "public, max-age=3600, s-maxage=3600");
      Object.entries(corsHeaders()).forEach(([k, v]) => headers.set(k, v));
      const len = upstream.headers.get("content-length");
      if (len) headers.set("Content-Length", len);
      return new Response(upstream.body, { status: 200, headers });
    }

    // /*.xml ou /*.xmltv (XMLTV plain text, avec compression de transport si client accepte)
    if (/\.xml$/.test(path) || /\.xmltv$/.test(path) || /\.txt$/.test(path)) {
      const accept = (req.headers.get("Accept-Encoding") || "").toLowerCase();
      if (accept.includes("gzip")) {
        const upstream = await fetchUpstream("master_epg.xml.gz");
        if (!upstream.ok) {
          return new Response(`Upstream ${upstream.status}`, {
            status: 502,
            headers: { "Content-Type": "text/plain; charset=utf-8", ...corsHeaders() },
          });
        }
        const headers = new Headers();
        headers.set("Content-Type", "application/xml; charset=utf-8");
        headers.set("Content-Encoding", "gzip");
        headers.set("Vary", "Accept-Encoding");
        headers.set("Cache-Control", "public, max-age=3600, s-maxage=3600");
        Object.entries(corsHeaders()).forEach(([k, v]) => headers.set(k, v));
        const len = upstream.headers.get("content-length");
        if (len) headers.set("Content-Length", len);
        return new Response(upstream.body, { status: 200, headers });
      }
      const upstream = await fetchUpstream("master_epg.xml");
      if (!upstream.ok) {
        return new Response(`Upstream ${upstream.status}`, {
          status: 502,
          headers: { "Content-Type": "text/plain; charset=utf-8", ...corsHeaders() },
        });
      }
      const headers = new Headers();
      headers.set("Content-Type", "application/xml; charset=utf-8");
      headers.set("Cache-Control", "public, max-age=3600, s-maxage=3600");
      Object.entries(corsHeaders()).forEach(([k, v]) => headers.set(k, v));
      const len = upstream.headers.get("content-length");
      if (len) headers.set("Content-Length", len);
      return new Response(upstream.body, { status: 200, headers });
    }

    return new Response(
      "Master EPG — extensions acceptees :\n" +
      "  Gzip binaire :  /*.gz, /*.xml.gz, /*.xmltv.gz, /*.tgz\n" +
      "  XML plain    :  /*.xml, /*.xmltv, /*.txt\n" +
      "Exemples :\n" +
      "  https://x.xcube.workers.dev/1.gz\n" +
      "  https://x.xcube.workers.dev/1.xml\n" +
      "  https://x.xcube.workers.dev/epg.xmltv\n" +
      "  https://x.xcube.workers.dev/guide.xml.gz\n",
      {
        status: 404,
        headers: { "Content-Type": "text/plain; charset=utf-8", ...corsHeaders() },
      }
    );
  },
};
