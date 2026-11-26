// On macOS, test whether MyGo accepts a physical Space as a modifier.
package main

import (
	"fmt"
	"log"

	"github.com/egoist/mygo"
)

func main() {
	mygo.App.WhenReady(func() {
		const chord = "Space+S"
		err := mygo.GlobalShortcut.Register(chord, func() {})
		if err != nil {
			fmt.Printf("%s rejected: %v\n", chord, err)
		} else {
			mygo.GlobalShortcut.Unregister(chord)
			fmt.Printf("%s registered; typing semantics not tested\n", chord)
		}
		mygo.App.Quit()
	})
	if err := mygo.App.Run(); err != nil {
		log.Fatal(err)
	}
}
