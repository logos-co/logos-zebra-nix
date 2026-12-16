# A regtest chain for wallet tests, run as processes beside the product, never in it:
# zebrad's command line on libzebrad_c (the smoke binary's serve mode), and lightwalletd.
{ pkgs, smoke, libzebrad_c }:

let
  lib = "${libzebrad_c}/lib/libzebrad_c${pkgs.stdenv.hostPlatform.extensions.sharedLibrary}";

  # `zebrad -c <zebrad.toml> start`, the one form the test scripts use.
  zebrad = pkgs.writeShellScriptBin "zebrad" ''
    if [ "$#" -ne 3 ] || [ "$1" != -c ] || [ "$3" != start ]; then
      echo "usage: zebrad -c <zebrad.toml> start" >&2
      exit 2
    fi
    exec ${smoke}/bin/zebrad-c-smoke ${lib} serve "$2"
  '';

  lightwalletd = import ./lightwalletd.nix { inherit pkgs; };
in
{
  inherit zebrad lightwalletd;

  # Both together: zebrad mines three blocks, lightwalletd serves the third, and SIGTERM
  # stops zebrad cleanly. NU8 activates at 2, so lightwalletd must parse a V7 coinbase.
  check = pkgs.runCommand "zebra-regtest-fixture-check" {
    __darwinAllowLocalNetworking = true;
    nativeBuildInputs = [ pkgs.curl pkgs.grpcurl ];
  } ''
    set -euo pipefail
    export HOME="$TMPDIR"
    cd "$TMPDIR"
    # Off the usual ports: a Darwin build shares the host's network.
    cat > zebrad.toml <<TOML
    [mining]
    miner_address = "tmLPctKo9j49rtCSKpwEBpLBeykiTGomGQs"
    [network]
    network = "Regtest"
    listen_addr = "127.0.0.1:38233"
    cache_dir = false
    [network.testnet_parameters.activation_heights]
    NU5 = 1
    NU6 = 1
    "NU6.1" = 1
    "NU6.2" = 1
    "NU6.3" = 1
    NU7 = 1
    NU8 = 2
    [rpc]
    listen_addr = "127.0.0.1:38232"
    enable_cookie_auth = false
    [state]
    cache_dir = "$TMPDIR/state"
    TOML
    rpc() {
      curl -s --max-time 120 -H 'content-type: application/json' \
        --data-binary "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":''${2:-[]}}" http://127.0.0.1:38232/
    }
    fail() { echo "FAIL: $1"; tail -n 30 zebrad.out node.log lwd.out lwd.log 2>/dev/null || true; exit 1; }

    ${zebrad}/bin/zebrad -c zebrad.toml start > zebrad.out 2>&1 &
    z=$!
    for _ in $(seq 1 240); do
      rpc getblockcount | grep -q '"result"' && break
      kill -0 "$z" 2>/dev/null || fail "zebrad exited"
      sleep 0.5
    done
    rpc generate '[3]' | grep -q '"result"' || fail "generate"

    ${lightwalletd}/bin/lightwalletd --no-tls-very-insecure --grpc-bind-addr 127.0.0.1:39067 \
      --http-bind-addr 127.0.0.1:39068 --rpchost 127.0.0.1 --rpcport 38232 --rpcuser x --rpcpassword x \
      --data-dir lwd --log-file lwd.log > lwd.out 2>&1 &
    l=$!
    tip=""
    for _ in $(seq 1 240); do
      tip=$(grpcurl -plaintext -max-time 5 127.0.0.1:39067 cash.z.wallet.sdk.rpc.CompactTxStreamer/GetLatestBlock 2>/dev/null || true)
      echo "$tip" | grep -q '"height": "3"' && break
      kill -0 "$l" 2>/dev/null || fail "lightwalletd exited"
      sleep 0.5
    done
    echo "$tip" | grep -q '"height": "3"' || fail "lightwalletd never served block 3: $tip"
    # GetLatestBlock needs no parsing; GetBlock does, and block 3 is past NU8.
    blk=$(grpcurl -plaintext -max-time 30 -d '{"height": 3}' 127.0.0.1:39067 cash.z.wallet.sdk.rpc.CompactTxStreamer/GetBlock 2>&1 || true)
    echo "$blk" | grep -q '"height": "3"' || fail "lightwalletd could not parse block 3: $blk"
    kill "$l"
    wait "$l" || true

    kill "$z"
    wait "$z" || fail "zebrad exited $? on SIGTERM"
    grep -q "stopped in" zebrad.out || fail "no clean stop"
    { echo "lightwalletd tip: $tip"; grep "stopped in" zebrad.out; } | tee "$out"
  '';
}
