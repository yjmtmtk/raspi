import script from "./install.sh?raw";

const REPO = "https://github.com/yjmtmtk/raspi";

export default {
  fetch(request: Request): Response {
    const url = new URL(request.url);
    if (url.protocol === "http:" && url.hostname === "pi.yjm.app") {
      url.protocol = "https:";
      return Response.redirect(url.href, 301);
    }
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response(null, { status: 405, headers: { allow: "GET, HEAD" } });
    }
    // bash に渡されても何も起きないよう、コメントで返す
    if (url.pathname !== "/") return text("# このアドレスには何もありません\n", 404);
    // ブラウザで開いた人には説明を見せる
    if (request.headers.get("accept")?.includes("text/html")) {
      return new Response(null, { status: 302, headers: { location: `${REPO}#readme`, vary: "accept" } });
    }
    return text(script, 200);
  },
};

function text(body: string, status: number): Response {
  return new Response(body, {
    status,
    headers: {
      "content-type": "text/plain; charset=utf-8",
      "cache-control": "no-cache",
      "x-content-type-options": "nosniff",
      vary: "accept",
    },
  });
}
