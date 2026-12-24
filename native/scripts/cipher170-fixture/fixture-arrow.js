// Synthetic third-generation player JS (not real YouTube code).
// Decipher: arrow assignment + helper object.
// n: String.fromCharCode(110) call site (no literal "n").
// Expected: decipher("ABC") == "CBA"
//           n("abc") == "abcz"
var Hl2 = {
  r: function(a) { a.reverse(); }
};
var Ar = a => {
  a = a.split("");
  Hl2.r(a);
  return a.join("");
};
var Nn2 = function(a) {
  var b = a.split("");
  b.push("z");
  return b.join("");
};
function applySig(c, d, sig) {
  s && d.set("sig", encodeURIComponent(Ar(sig)));
}
function applyN(a) {
  var b = a.get(String.fromCharCode(110));
  b && (b = Nn2(b), a.set(String.fromCharCode(110), b));
}
