package main

import (
	"encoding/json"
	"fmt"
	"os"
	"sort"

	"github.com/aviate-labs/agent-go/candid/did"
)

func main() {
	var cases map[string]string
	if err := json.NewDecoder(os.Stdin).Decode(&cases); err != nil {
		panic(err)
	}
	var names []string
	for name := range cases {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		doc, err := did.ParseDID([]rune(cases[name]))
		if err != nil {
			fmt.Println(name, "parse rejected")
			continue
		}
		defs := map[string]did.Data{}
		for _, d := range doc.Definitions {
			if t, ok := d.(did.Type); ok {
				defs[t.Id] = t.Data
			}
		}
		env := did.NewTypeEnv(defs)
		for _, svc := range doc.Services {
			t, err := env.IDLType(svc)
			if err != nil {
				fmt.Println(name, "type rejected")
				continue
			}
			fmt.Printf("%s parsed %d methods, converted %T\n", name, len(svc.Methods), t)
		}
	}
}
