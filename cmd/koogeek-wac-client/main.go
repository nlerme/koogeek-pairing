// koogeek-wac-client is a small wrapper around WACResearch/waclib.
// It intentionally reads the target Wi-Fi password from standard input so the
// password is not exposed in process command-line arguments.
//
// Copyright (C) 2026 Nicolas Lermé
// SPDX-License-Identifier: LGPL-3.0-only

package main

import (
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"strings"

	"github.com/BertoldVdb/WACResearch/waclib"
)

func main() {
	destination := flag.String("destination", "", "Skip discovery and use this WAC server address")
	deviceName := flag.String("name", "koogeek-pairing", "Name to send to the accessory")
	ssid := flag.String("ssid", "", "Target Wi-Fi SSID")
	airplay := flag.String("airplay", "", "Optional AirPlay key")
	insecure := flag.Bool("insecure", false, "Do not attempt to validate the device")
	passwordStdin := flag.Bool("password-stdin", false, "Read the target Wi-Fi password from standard input")
	flag.Parse()

	if strings.TrimSpace(*ssid) == "" {
		log.Fatal("missing required -ssid parameter")
	}
	if !*passwordStdin {
		log.Fatal("missing required -password-stdin flag")
	}

	passwordBytes, err := io.ReadAll(os.Stdin)
	if err != nil {
		log.Fatalf("failed to read password from stdin: %v", err)
	}
	password := string(passwordBytes)

	client := waclib.NewClient()
	client.Insecure = *insecure

	destAddr := *destination
	deviceID := ""
	if destAddr == "" {
		log.Println("Searching for WAC accessory")
		discovery, err := waclib.ClientDiscoverService("")
		if err != nil {
			log.Fatalf("failed to discover accessory: %v", err)
		}
		log.Printf("Found accessory %s at %s", discovery.DeviceID, discovery.Addr)
		destAddr = discovery.Addr
		deviceID = discovery.DeviceID
	}

	configReq := waclib.ConfigRequest{
		DeviceName: *deviceName,
		SSID:       *ssid,
		Password:   password,
		AirplayKey: *airplay,
	}

	response, err := client.Configure(destAddr, configReq)
	if err != nil {
		log.Fatalf("failed to configure accessory: %v", err)
	}

	log.Println("Accessory configured")
	if response != nil {
		printIfGiven := func(label string, value string) {
			if value != "" {
				log.Printf("%s: %s", label, value)
			}
		}
		printIfGiven("DeviceName", response.DeviceName)
		printIfGiven("Model", response.Model)
		printIfGiven("SerialNumber", response.SerialNumber)
		printIfGiven("FirmwareVersion", response.FirmwareVersion)
		printIfGiven("HardwareVersion", response.HardwareVersion)
		printIfGiven("BundleSeed", response.BundleSeed)
	}

	if *destination != "" {
		return
	}

	log.Println("Waiting for the accessory to join the configured Wi-Fi network")
	var discovery waclib.ServiceDiscoveryResult
	for i := 0; i < 60; i += 10 {
		discovery, err = waclib.ClientDiscoverService(deviceID)
		if err == nil {
			fmt.Printf("Accessory is configured and reachable at %s\n", discovery.Addr)
			return
		}
		log.Println("Not ready yet...")
	}

	log.Fatalf("accessory was configured but could not be rediscovered: %v", err)
}
