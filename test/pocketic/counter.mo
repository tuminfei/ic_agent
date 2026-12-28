persistent actor {
  var count : Nat = 0;
  public query func get() : async Nat { count };
  public func increment() : async Nat { count += 1; count };
  public func reject() : async Nat { assert false; count };
}
