// A short-lived, USB-only transport for PadSide's MacExtend receiver.
// Android's TCP server in adb reverse can hold small writes for a delayed ACK.
// Receive on an Android abstract Unix socket, and deliver to MacExtend over
// a private loopback port with TCP_NODELAY. No file input, no LAN listeners.
package main

import (
	"bufio"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

// Android SurfaceView uses System.nanoTime(), i.e., CLOCK_MONOTONIC.
func clockUS() int64 {
	var ts syscall.Timespec
	_, _, e := syscall.Syscall(syscall.SYS_CLOCK_GETTIME, 1, uintptr(unsafe.Pointer(&ts)), 0)
	if e != 0 {
		return 0
	}
	return int64(ts.Sec)*1000000 + int64(ts.Nsec)/1000
}
func serve() error {
	if len(os.Args) < 2 || len(os.Args) > 4 {
		return errors.New("usage: padstream display-port [receiver-port] [pacing-ms]")
	}
	id, err := strconv.Atoi(os.Args[1])
	if err != nil || id < 1024 || id > 65535 {
		return errors.New("invalid display port")
	}
	listen := 0
	if len(os.Args) > 2 {
		listen, err = strconv.Atoi(os.Args[2])
		if err != nil || listen != 0 && (listen < 1024 || listen > 65535) {
			return errors.New("invalid receiver port")
		}
	}
	pacing := 0
	if len(os.Args) > 3 {
		pacing, err = strconv.Atoi(os.Args[3])
		if err != nil || pacing < 0 || pacing > 52 {
			return errors.New("invalid interval")
		}
	}
	s, e := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: listen})
	if e != nil {
		return e
	}
	defer s.Close()
	fmt.Printf("READY %d\n", s.Addr().(*net.TCPAddr).Port)
	// No receiver -> finish. Permit a short receiver restart on rotation.
	stop := time.Now().Add(65 * time.Second)
	for {
		_ = s.SetDeadline(stop)
		c, err := s.AcceptTCP()
		if err != nil {
			return err
		}
		_ = c.SetNoDelay(true)
		if e := session(c, id, pacing); e != nil && e != io.EOF && !strings.Contains(e.Error(), "closed network connection") {
			fmt.Println("stream ended", e)
		}
		_ = c.Close()
		stop = time.Now().Add(5 * time.Second)
	}
}
func session(c *net.TCPConn, id int, pacing int) error {
	// A USB HELLO must arrive first. Only supported dimensions are accepted.
	h := make([]byte, 15)
	_ = c.SetReadDeadline(time.Now().Add(3 * time.Second))
	if _, e := io.ReadFull(c, h); e != nil {
		return e
	}
	if h[0] != 1 || binary.BigEndian.Uint32(h[1:5]) != 10 || (binary.BigEndian.Uint16(h[5:7]) != 1 && binary.BigEndian.Uint16(h[5:7]) != 2) {
		return errors.New("invalid receiver")
	}
	w := int(binary.BigEndian.Uint16(h[7:9]))
	hh := int(binary.BigEndian.Uint16(h[9:11]))
	if w < 320 || hh < 320 || w*hh > 4096*2560 || w > 4096 || hh > 4096 || w%2 != 0 || hh%2 != 0 || (h[6] == 2 && (h[14]&0xfc != 0 || h[14]&3 == 0 || h[13] < 30 || h[13] > 144)) {
		return errors.New("invalid panel size")
	}
	link, err := net.DialTimeout("unix", fmt.Sprintf("@padside_usb_%d", id), time.Second)
	if err != nil {
		return err
	}
	defer link.Close()
	if _, e := link.Write(h); e != nil {
		return e
	}
	fmt.Printf("CONNECTED %dx%d %d Hz\n", w, hh, h[13])
	done := make(chan struct{})
	defer close(done)
	go func() {
		defer link.Close()
		var msg [96]byte
		for {
			_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
			if _, e := io.ReadFull(c, msg[:5]); e != nil {
				return
			}
			count := int(binary.BigEndian.Uint32(msg[1:5]))
			if !((msg[0] == 2 && count == 6) || (msg[0] == 3 && count == 7) || (msg[0] == 4 && count == 0) || (msg[0] == 5 && count == 8) || (msg[0] == 11 && count == 10 && h[6] == 2)) {
				return
			}
			if _, e := io.ReadFull(c, msg[5:5+count]); e != nil {
				return
			}
			_ = link.SetWriteDeadline(time.Now().Add(1 * time.Second))
			if _, e := link.Write(msg[:5+count]); e != nil {
				return
			}
			select {
			case <-done:
				return
			default:
			}
		}
	}()
	reader := bufio.NewReaderSize(link, 96*1024)
	msg := make([]byte, 1024*1024)
	start := time.Now()
	prev := start
	var t0, lastPTS int64
	clockOrigin := clockUS()
	var phase time.Duration
	var total, n, late, stalls int
	for {
		_ = link.SetReadDeadline(time.Now().Add(5 * time.Second))
		if _, e := io.ReadFull(reader, msg[:5]); e != nil {
			return e
		}
		size := int(binary.BigEndian.Uint32(msg[1:5]))
		if size > 16*1024*1024 || (msg[0] != 0x81 && msg[0] != 0x82 && msg[0] != 0x85 && msg[0] != 0x86) {
			return errors.New("unexpected video packet")
		}
		if len(msg) < size+5 {
			b := make([]byte, size+5)
			copy(b, msg[:5])
			msg = b
		}
		if _, e := io.ReadFull(reader, msg[5:5+size]); e != nil {
			return e
		}
		if msg[0] == 0x82 && size > 9 {
			now := time.Now()
			ts := int64(binary.BigEndian.Uint64(msg[6:14]))
			if t0 == 0 {
				t0 = ts
			}
			dt := time.Duration(ts-t0) * time.Microsecond
			skew := now.Sub(start) - dt
			if n == 0 || now.Sub(prev) > time.Millisecond*150 {
				phase = skew
			}
			if skew < phase {
				phase = skew
			} else if skew > phase+time.Millisecond*15 && now.Sub(prev) > time.Millisecond*70 {
				phase = skew
			} else {
				phase += time.Microsecond * 3
			}
			if now.Sub(prev) > time.Millisecond*20 && now.Sub(prev) < time.Millisecond*150 {
				stalls++
			}
			prev = now
			n++
			total += size
			if pacing > 0 && clockOrigin != 0 {
				// Keep the encoded cadence but give the receiver a timestamp in its
				// own timebase. Its decoder releases frames straight to a SurfaceView.
				target := clockOrigin + (dt + phase).Microseconds() + int64(pacing)*1000
				current := clockUS()
				if target < current {
					late++
				}
				if target < current-90000 || target > current+85000 {
					phase = skew
					clockOrigin = current - now.Sub(start).Microseconds()
					target = current + int64(pacing)*1000
					lastPTS = 0
				}
				if target <= lastPTS {
					target = lastPTS + 1
				}
				lastPTS = target
				binary.BigEndian.PutUint64(msg[6:14], uint64(target))
			}
			if n%720 == 0 {
				fmt.Printf("VIDEO frames=%d delayed=%d gaps=%d bytes=%d\n", n, late, stalls, total)
			}
		}
		_ = c.SetWriteDeadline(time.Now().Add(time.Second))
		if _, err := c.Write(msg[:5+size]); err != nil {
			return err
		}
		if msg[0] == 0x86 {
			return nil
		}
	}
}
func main() {
	runtime.GOMAXPROCS(2)
	if err := serve(); err != nil {
		fmt.Println("END", err)
	}
}
