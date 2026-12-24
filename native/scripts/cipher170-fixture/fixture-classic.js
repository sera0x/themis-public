// Synthetic CLASSIC-generation player JS (not real YouTube code).
// Decipher: var assignment + helper object. n: array-indexed.
// Expected: decipher("ABCDEFGHIJ") == "HGFEACBD"
//           n("abc123") == "321cbax"
var Ab = {
  r: function(a) { a.reverse(); },
  s: function(a, b) { a.splice(0, b); },
  w: function(a, b) { var c = a[0]; a[0] = a[b % a.length]; a[b % a.length] = c; }
};
var Xy = function(a) {
  a = a.split("");
  Ab.w(a, 3);
  Ab.r(a);
  Ab.s(a, 2);
  return a.join("");
};
var Nf = [function(a) {
  var b = a.split("");
  b.reverse();
  return b.join("") + "x";
}];
// Decoy split/join function (longer, no helper calls): generic
// extraction must not pick this over Xy.
var Decoy = function(a) {
  var b = a.split("");
  for (var i = 0; i < b.length; i++) { b[i] = b[i].toUpperCase(); }
  return b.join("") + "decoy-padding-padding-padding";
};
// Classic call sites.
function applySig(c, d, sig) {
  s && d.set("sig", encodeURIComponent(Xy(sig)));
}
function applyN(a) {
  var b;
  a.D && (b = a.get("n")) && (b = Nf[0](b), a.set("n", b));
}
