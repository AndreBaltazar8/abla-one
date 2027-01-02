#!/usr/bin/env bash
# Dispatch must call the declaration, even when lookup accepts another spelling.
set -euo pipefail
cd "$(dirname "$0")/../.."
ablac=$(realpath -s "${ABLAC:-../ablac/build/ablac}")
mkdir -p build
work=$(mktemp -d "$PWD/build/route-identity.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cp -R src "$work/src"
mkdir "$work/app"
cp tests/remote/app/abla.toml "$work/app/"
cd "$work/app"
cat > plain.ab <<'AB'
@server
fun siblingRoute(): int = 2
AB
cat > qualified.ab <<'AB'
@server
fun qualifiedRoute(): int = 3
@server
fun sameName(): int = 4
AB
echo 'fun sameName(): int = 99' > other.ab
cat > server.ab <<'AB'
import "abla/json"
import "abla/http"
import "../src/server/http.ab" as serverHttp
import "../src/server/remote.ab"
import "plain.ab"
import "other.ab" as other
import "qualified.ab" as qualified
@server
fun entryRoute(): int = 1
fun main: int {
    val caller = OneCaller(OnePrincipal("tester"))
    val body = jsonObject([], [])
    if (oneServerDispatch("entryRoute", body, caller).body != "1") return 1
    if (oneServerDispatch("siblingRoute", body, caller).body != "2") return 2
    if (oneServerDispatch("qualifiedRoute", body, caller).body != "3") return 3
    if (oneServerDispatch("sameName", body, caller).body != "4") return 4
    if (other.sameName() != 99) return 5
    if (siblingRoute() != 2 || qualified.qualifiedRoute() != 3) return 6
    val request = HttpRequest("POST", "/one/entryRoute", "", [], "", ["route"], ["entryRoute"])
    if (oneServerHandler(request).status != 403) return 7
    0
}
AB
"$ablac" build server.ab -o "$work/server" --fast --no-cache
"$work/server"
echo 'PASS entry, sibling, qualified and same-name routes'
