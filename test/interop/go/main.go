// Offline-only peer. Disposable keys arrive on stdin and never enter diagnostics.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"reflect"
	"time"

	agent "github.com/aviate-labs/agent-go"
	"github.com/aviate-labs/agent-go/candid"
	"github.com/aviate-labs/agent-go/candid/idl"
	"github.com/aviate-labs/agent-go/certification"
	"github.com/aviate-labs/agent-go/certification/hashtree"
	"github.com/aviate-labs/agent-go/identity"
	"github.com/aviate-labs/agent-go/leb128"
	"github.com/aviate-labs/agent-go/principal"
	"github.com/fxamacker/cbor/v2"
)

type input struct {
	Type, PEM, Ruby, Arg, Root, Cert string
	Clock                            int64
}

func check(err error) {
	if err != nil {
		panic("invalid fixture")
	}
}

func raw(s string) []byte {
	b, err := hex.DecodeString(s)
	check(err)
	return b
}

func proof(in input) bool {
	var cert certification.Certificate
	check(cbor.Unmarshal(raw(in.Cert), &cert))
	if certification.VerifyCertificate(cert, principal.MustDecode("aaaaa-aa"), raw(in.Root)) != nil {
		return false
	}
	if in.Clock == 0 {
		return cert.VerifyTime(5*time.Minute) == nil
	}
	// VerifyTime only exposes wall time. Use the same archived clock as Ruby.
	ts, err := cert.Tree.Lookup(hashtree.Label("time"))
	check(err)
	n, err := leb128.DecodeUnsigned(bytes.NewReader(ts))
	check(err)
	return n.IsInt64() && n.Int64() >= in.Clock-300e9 && n.Int64() <= in.Clock+60e9
}

func vector(name string) []byte {
	var t idl.Type
	var v any
	text := idl.TextType{}
	switch name {
	case "empty":
		b, err := candid.Encode(nil, nil)
		check(err)
		return b
	case "blob":
		t, v = idl.NewVectorType(idl.Nat8Type()), []byte{0, 128, 255}
	case "opt":
		t, v = idl.NewOptionalType(text), "ok"
	case "variant":
		t, v = idl.NewVariantType(map[string]idl.Type{"ok": text}), idl.Variant{Name: "ok", Value: "yes", Type: text}
	case "record":
		t, v = idl.NewRecordType(map[string]idl.Type{"名": text}), map[string]any{"名": "值"}
	case "nat":
		t, v = idl.NatType{}, idl.NewNatFromString("340282366920938463463374607431768211457")
	default:
		panic("unknown vector")
	}
	b, err := candid.Encode([]idl.Type{t}, []any{v})
	check(err)
	return b
}

// Compare the decoded values independently of the encoder. Candid field
// names are represented by their numeric wire labels after generic decoding.
func matches(name string, values []any) bool {
	if name == "empty" {
		return len(values) == 0
	}
	if len(values) != 1 {
		return false
	}
	switch name {
	case "blob":
		return reflect.DeepEqual(values[0], []any{uint8(0), uint8(128), uint8(255)})
	case "opt":
		return values[0] == "ok"
	case "variant":
		v, ok := values[0].(*idl.Variant)
		return ok && v.Name == idl.HashString("ok") && v.Value == "yes"
	case "record":
		return reflect.DeepEqual(values[0], map[string]any{idl.HashString("名"): "值"})
	case "nat":
		n, ok := values[0].(idl.Nat)
		return ok && n.String() == "340282366920938463463374607431768211457"
	}
	return false
}

func main() {
	var in input
	check(json.NewDecoder(os.Stdin).Decode(&in))
	if in.Cert != "" {
		fmt.Println(proof(in))
		return
	}
	arg := raw(in.Arg)
	var id identity.Identity
	var err error
	switch in.Type {
	case "ed25519":
		id, err = identity.NewEd25519IdentityFromPEM([]byte(in.PEM))
	case "p256":
		id, err = identity.NewPrime256v1IdentityFromPEM([]byte(in.PEM))
	case "secp256k1":
		id, err = identity.NewSecp256k1IdentityFromPEMWithoutParameters([]byte(in.PEM))
	default:
		expected := vector(in.Type)
		_, values, err := candid.Decode(arg)
		check(err)
		if !matches(in.Type, values) {
			panic("value mismatch")
		}
		if !bytes.Equal(expected, arg) {
			panic("wire mismatch")
		}
		fmt.Printf("%x\n", expected)
		return
	}
	check(err)
	msg := []byte("ic-agent-ruby-fixture")
	sig := raw(in.Ruby)
	if !id.Verify(msg, sig) || id.Verify([]byte("changed"), sig) {
		panic("signature mismatch")
	}
	signed, err := id.Sign(msg)
	check(err)
	var value string
	check(candid.Unmarshal(arg, []any{&value}))
	if value != "测试" {
		panic("text mismatch")
	}
	encoded, err := candid.Marshal([]any{"测试"})
	check(err)
	rid := agent.NewRequestID(agent.Request{Type: "query", Sender: id.Sender(), IngressExpiry: 127, Arguments: encoded})
	fmt.Printf("%s\n%x\n%x\n%x\n", id.Sender().String(), signed, rid[:], encoded)
	fmt.Printf("%x\n", id.PublicKey())
}
