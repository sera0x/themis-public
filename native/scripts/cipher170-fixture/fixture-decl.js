// Synthetic second-generation player JS (not real YouTube code).
// Decipher: function declaration + helper object.
// n: named var function via get("n") assignment call site.
// Expected: decipher("ABC") == "CBA"
//           n("abc") == "bcd"
var Hl = {
  r: function(a) { a.reverse(); }
};
function Dc(a) {
  a = a.split("");
  Hl.r(a);
  return a.join("");
}
var Nn = function(a) {
  return a.split("").map(function(c) {
    return String.fromCharCode(c.charCodeAt(0) + 1);
  }).join("");
};
function applySig(c, d, sig) {
  c && d.set("signature", encodeURIComponent(Dc(sig)));
}
function applyN(a) {
  var b = a.get("n");
  b && (b = Nn(b), a.set("n", b));
}
