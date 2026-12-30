// Two synthetic ICRC-3 blocks. See archive_vector.py for the independent witness.
import Prim "mo:prim";
persistent actor class Fixture(left : Text, right : Text, root : Blob, witness : Blob, parent : Blob) {
  type Value = { #Map : [(Text, Value)]; #Nat : Nat; #Blob : Blob };
  type Args = [{start : Nat; length : Nat}];
  type Page = {log_length : Nat; blocks : [{id : Nat; block : Value}];
    archived_blocks : [{args : Args; callback : shared query Args -> async Page}] };
  Prim.setCertifiedData(root);

  public query func icrc3_get_tip_certificate() : async ?{certificate : Blob; hash_tree : Blob} {
    switch (Prim.getCertificate()) {
      case null null;
      case (?certificate) ?{certificate; hash_tree = witness};
    }
  };

  public query func icrc3_get_blocks(_ : Args) : async Page {
    let a = actor(left) : actor {history : shared query Args -> async Page};
    let b = actor(right) : actor {history : shared query Args -> async Page};
    {log_length = 2; blocks = []; archived_blocks = [
      {args = [{start = 1; length = 1}]; callback = b.history},
      {args = [{start = 0; length = 1}]; callback = a.history}
    ]}
  };

  public query func history(args : Args) : async Page {
    let id = args[0].start;
    assert (if (left == "first") id == 0 else id == 1);
    let block : Value = if (id == 0) #Map([("n", #Nat(1))]) else #Map([("phash", #Blob(parent))]);
    {log_length = 2; blocks = [{id; block}]; archived_blocks = []}
  };
}
