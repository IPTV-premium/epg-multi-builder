// Cloudflare Worker for IPTV-premium/epg-multi-builder
// URL: https://m.xcube.workers.dev/1.gz  (or any path ending in .gz)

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
    headers: { "User-Agent": "epg-multi-proxy/1.0" },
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

    // Index / help
    if (path === "" && req.method === "GET" && url.searchParams.has("help")) {
      const body = [
        "epg-multi-proxy",
        "",
        "  / or /*.gz   -> merged_epg.xml.gz (30k+ channels, 1.1M+ programmes)",
        "  /raw.xml     -> merged_epg.xml (raw XML, ~375 MB)",
      ].join("\n");
      return new Response(body, {
        status: 200,
        headers: { "Content-Type": "text/plain; charset=utf-8", ...corsHeaders() },
      });
    }

    // Toute URL finissant par .gz / .xml.gz / .xmltv.gz / .tgz sert le fichier .gz
    if (
      path === "" ||
      path === "gz" ||
      path === "xmltv" ||
      /\.gz$/.test(path) ||
      /\.tgz$/.test(path) ||
      /\.xmltv\.gz$/.test(path)
    ) {
      const upstream = await fetchUpstream("merged_epg.xml.gz");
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

    // /*.xml ou /*.xmltv (XMLTV plain, compression transparente si supportee)
    if (/\.xml$/.test(path) || /\.xmltv$/.test(path) || /\.txt$/.test(path)) {
      const accept = (req.headers.get("Accept-Encoding") || "").toLowerCase();
      if (accept.includes("gzip")) {
        const upstream = await fetchUpstream("merged_epg.xml.gz");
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
      const upstream = await fetchUpstream("merged_epg.xml");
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

    return new Response("Use a path ending in .gz or .xml. Examples: /1.gz, /0.gz, /epg.xml.gz, /epg.xml", {
      status: 404,
      headers: { "Content-Type": "text/plain; charset=utf-8", ...corsHeaders() },
    });
  },
};
