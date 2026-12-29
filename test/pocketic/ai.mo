// Deterministic application mock. No inference, network calls or tool execution.
persistent actor {
  type Message = { #user : Text; #assistant : Text };
  type Action = { #request; #result : { id : Text; value : Text } };
  type Response = { #tool : { id : Text; name : Text }; #done : Text };

  public func chat(history : [Message]) : async Text {
    if (history == [#user("你好")]) return "你好！";
    assert history == [#user("你好"), #assistant("你好！"), #user("再见")];
    "再见！"
  };

  public func tools(action : Action) : async Response {
    switch action {
      case (#request) #tool({ id = "example-1"; name = "weather" });
      case (#result result) {
        assert result.id == "example-1" and result.value == "sunny";
        #done("ok")
      }
    }
  };
}
