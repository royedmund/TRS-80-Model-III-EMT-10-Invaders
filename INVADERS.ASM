; ============================================================================
; STAR SIEGE v0.9.3 - General MIDI 1 - TRS-80 Model III
; Original recreation inspired by Space Intruders (1980), not a port of its code.
; Original Space Invaders-style game. MIT licence - see LICENSE.
; ============================================================================
; TARGET AND ASSUMPTIONS
;   48K Model III, LDOS 5.3.1, 64 columns x 16 rows, Z80.
;   Select the actual LDOS timer frequency (25 or 30 Hz) at the menu.
;   LDOS interrupts must remain active to update TIMER$. No DI/EI or custom ISR.
;   Model I and TRSDOS compatibility have not been established.
;   MIDI is optional: shared Pico 2 v0.4 live MIDI interface, 19200 8N1 required.
;   Audio is exclusively MIDI; no cassette-port writes.
;
; HARDWARE INTERFACE (addresses in hexadecimal)
;   3800-38FF  memory-mapped keyboard matrix (active-high key bits).
;   3810       bits 2..5 = '2'..'5' (clock and audio transport).
;   3840       bit 0 ENTER, 1 CLEAR, 2 BREAK, 5 LEFT, 6 RIGHT, 7 SPACE.
;   3C00-3FFF  1024-byte video RAM, one byte per character cell.
;   402D       LDOS return-to-DOS entry used at exit.
;   4288       low byte of LDOS TIMER$ (wraps from FF to 00).
;   E8/E9/EA   serial board configuration; EA read bit 6 = TX ready.
;   EB         UART transmit data register; write raw binary MIDI bytes.
;   Audio is exclusively MIDI; no cassette-port writes.
;
; MEMORY LAYOUT
;   See generated INVADERS.MAP for exact addresses; origin 6000H.
;   35 alien flags, two shield rows, 1K back buffer, 128-byte private stack.
;   MIDI uses a small foreground queue; DOS memory is not overwritten.
;   New sprite data is original; 6x3 pixel masks packed into TRS-80 blocks.

; CONTROL FLOW
;   start -> menu + automatic title_intro -> begin -> newwave -> frame_wait.
;   menu -> demo_start -> begin -> same frame loop -> demo_end -> menu.
;   Audio is exclusively MIDI; no cassette-port writes.
;   Each observed timer change: player, shot, aliens, bomb, render/collisions,
;   Audio is exclusively MIDI; no cassette-port writes.
;   gameover -> again -> menu; BREAK -> quit -> LDOS.
;   Game ticks are sampled; music separately consumes elapsed LDOS ticks.
;   No DOS disk I/O during play. Screen and audio share the foreground CPU.
;
; CALLING CONVENTION
;   No general callee-save convention: assume AF/BC/DE/HL are volatile unless
;   explicitly stated. The code uses memory variables across routine calls.
;   Comments specify local contracts, flags and important side effects.
;   Tail JP to a routine ending in RET reuses the caller's return address.
;   Generated music tables must stay between the two exact marker comments;
;   make_intro.py and embed_intro.py regenerate them, build.py assembles CMD.
; ============================================================================
org 0x6000

; ==========================================================================
; 01 / ENTRY, MENU AND IDLE TIMER
; ==========================================================================
; Save the caller stack, switch to private stack, clear MIDI enable and
; initialise audio state. No arguments from LDOS are consumed.
start:
    ld (savedsp),sp
    ld sp,stacktop
    xor a
    ld (midi),a
    ld a,5                   ; Default 25 Hz until user chooses clock.
    ld (musicrate),a

; Clear the off-screen buffer and write zero-terminated menu strings at
; fixed offsets (row*64+column), then copy the whole buffer to video RAM.
menu:
    xor a
    ld (demo),a
    ld (midi),a
    ld (introactive),a
    call blank
    ld hl,pointsmsg
    ld de,screen+80
    call text
    ld hl,title
    ld de,screen+210
    call text
    ld hl,help1
    ld de,screen+330
    call text
    ld hl,help2
    ld de,screen+457
    call text
    ld hl,help3
    ld de,screen+585
    call text
    ld hl,help4
    ld de,screen+714
    call text
    ld hl,demomsg
    ld de,screen+840
    call text
    call present
    ; Sample a held clock-selection key before starting the title.
    ld a,(0x3810)
    bit 2,a
    jp nz,menu_initial25
    bit 3,a
    jp z,menu_initial_ready
    ld a,6
    jp menu_initial_store
menu_initial25:
    ld a,5
menu_initial_store:
    ld (musicrate),a
menu_initial_ready:
    call show_audio_mode
    call menu_timer_reset
    call live_open
    call menu_timer_reset
    ld a,(midi)
    or a
    jp z,menu_wait
    call title_intro

; 2/3 select 25/30 Hz LDOS timer. One live MIDI transport.
menu_wait:
    call intro_loop
    ld a,(0x3840)
    bit 2,a
    jp nz,quit
    ld a,(0x3810)
    bit 2,a
    jp nz,clock25
    bit 3,a
    jp nz,clock30
    jp menu_actions
clock30:
    ld b,6
    jp clock_set
clock25:
    ld b,5
clock_set:
    ld a,(musicrate)
    cp b
    jp z,menu_actions
clock_changed:
    ld a,b
    ld (musicrate),a
    call show_audio_mode
    call menu_timer_reset
    ld a,(introactive)
    or a
    jp z,menu_actions
    call intro_cleanup
    ld a,(midi)
    or a
    jp z,menu_intro_failed
    call title_intro
    jp menu_actions
menu_intro_failed:
    xor a
    ld (introactive),a
menu_actions:
    ld a,(0x3840)
    bit 7,a
    jp nz,demo_start
    bit 1,a
    jp nz,menu_skip
    bit 0,a
    jp nz,menu_music
menu_idle:
    ld a,(introactive)
    or a
    jp nz,menu_wait
    ; Six seconds of inactivity (150 or 180 ticks, both below wrap).
    ld a,(musicrate)
    cp 5
    ld b,150
    jp z,menu_limit
    ld b,180
menu_limit:
    ld a,(menutick)
    ld c,a
    ld a,(0x4288)
    sub c
    cp b
    jp nc,demo_start
    jp menu_wait
show_audio_mode:
    ld hl,raw25msg
show_clock:
    ld a,(musicrate)
    cp 5
    jp z,show_mode_text
    ld de,20
    add hl,de
show_mode_text:
    ld de,0x3c00+970
    jp text

menu_timer_reset:
    ld a,(0x4288)
    ld (menutick),a
    ret
menu_skip:
menu_music:
    call menu_prepare
    jp begin_release

; Reuse an active title session after draining its notes; otherwise open
; a new session. The normal game setup restores the gameplay instruments.
menu_prepare:
    ld a,(introactive)
    or a
    jp z,live_open
    xor a
    ld (introactive),a
    jp intro_cleanup

; Open the existing live protocol; bounded UART and GM reset settling.
live_open:
    ld a,1
    ld (midi),a
    xor a
    out (0xe8),a
    ld (qpos),a
    ld a,0xff
    out (0xe9),a
    ld a,0x6f
    out (0xea),a
    ld hl,gm_open
    ld a,7
    call queue_copy
    call intro_flush
    jp nz,intro_fault
    ld a,(0x4288)
    ld d,a
    ld bc,65535
gm_wait:
    ld a,(0x4288)
    sub d
    cp 4
    jp nc,gm_ready
    dec bc
    ld a,b
    or c
    jp nz,gm_wait
    jp live_close_fault
gm_ready:
    ld hl,setup_midi
    ld a,16
    call queue_copy
    call intro_flush
    ret z
live_close_fault:
    call live_close
    jp intro_fault

; ==========================================================================
; 02 / START A NEW GAME (ALSO USED BY ATTRACT MODE)
; ==========================================================================
; Reset score to four ASCII zero digits, three lives and wave 1.
; Reset the software MIDI queue and melody state. If MIDI is enabled,
; queue the GM program setup.
; Jump to newwave; later waves bypass this score/lives reset.
begin:
    ld hl,score
    ld b,4
    ld a,48
score_reset:
    ld (hl),a
    inc hl
    djnz score_reset
    ld a,3
    ld (lives),a
    ld a,1
    ld (wave),a
    xor a
    ld (qcount),a
    ld (qpos),a
    ld (musicindex),a
    ld (musiclive),a
    ld (oldbass),a
    ld (oldupper),a
    ld (fxactive),a
    ld (fxwait),a
    ld (ufoaudio),a
    ld (ufophase),a
    ld (ending),a
    ld (effect),a
    ld (musicwait),a
    ld a,1
    ld (musicwait),a
    ld a,(midi)
    or a
    jp z,newwave
    ld a,(0x4288)
    ld (musicclock),a
    ld hl,setup_midi
    ld a,16
    call queue_copy
    jp newwave

; =====================================================================
; ATTRACT MODE: reuse normal game rules; only input and audio differ.
; SPACE starts manually, idle timer also starts it. Release the triggering
; key before accepting a cancellation. No score can change the high score.
; AI intercepts the mystery ship, then targets the nearest alien in the lowest live row.
; 500/600 observed updates (~20 seconds, longer if frames are missed).
; =====================================================================
demo_start:
    ld a,1
    ld (demo),a
    ld (demogate),a
    ld hl,500
    ld a,(musicrate)
    cp 5
    jp z,demo_duration
    ld hl,600
demo_duration:
    ld (demoticks),hl
    call menu_prepare
    jp begin

; Input A from keyboard matrix. Return NZ on a cancellation; Z otherwise.
; Gate stops the SPACE key that launched the demo also cancelling it.
demo_cancel:
    and 227                    ; ENTER, CLEAR, LEFT, RIGHT, SPACE
    ld b,a
    ld a,(demogate)
    or a
    jp z,demo_cancel_ready
    ld a,b
    or a
    jp nz,demo_cancel_ignore
    ld (demogate),a
demo_cancel_ignore:
    xor a
    ret
demo_cancel_ready:
    ld a,b
    or a
    ret

; Return from gameplay, attract or game-over to menu. Wait for cancellation
; keys to be released, then redraw menu. BREAK works even while held.
demo_end:
    call midi_stop
    xor a
    ld (demo),a
    ld (midi),a
demo_release:
    ld a,(0x3840)
    bit 2,a
    jp nz,quit
    and 227
    jp nz,demo_release
    jp menu

; Return synthetic keyboard bits: UFO first, lowest live row second.
; A laser takes 13 updates from launch to row 1; the UFO moves right
; one cell per update. Lead its future four-cell hitbox, not its current X.
; Player left edge = shot column - 1. No intercept once UFO will despawn.
demo_keys:
    ld a,(ufox)
    or a
    jp z,demo_aliens
    cp 48
    jp nc,demo_ufo_late
    add a,12
    ld c,a
    ld b,4
    jp demo_aim_range
demo_ufo_late:
    ; No new shot can reach the ship before it leaves the screen.
    jp demo_no_key

; Scan the 35 live flags from bottom row to top, seven columns per row.
; Within the first nonempty row choose minimum horizontal distance.
; Equal distance uses the leftmost alien for deterministic behaviour.
demo_aliens:
    ld hl,aliens+28
    ld a,5
    ld (demo_rows),a
demo_scan_row:
    ld a,(px)
    ld d,a
    ld e,255
    ld a,(ax)
    ld c,a
    ld b,7
demo_scan_col:
    ld a,(hl)
    or a
    jp z,demo_scan_next
    ld a,c
    sub d
    jp nc,demo_dist
    ld a,d
    sub c
demo_dist:
    cp e
    jp nc,demo_scan_next
    ld e,a
    ld a,c
    ld (demo_target),a
demo_scan_next:
    inc hl
    ld a,c
    add a,7
    ld c,a
    djnz demo_scan_col
    ld a,e
    cp 255
    jp nz,demo_alien_found
    ld de,65522
    add hl,de
    push hl
    ld hl,demo_rows
    dec (hl)
    pop hl
    jp z,demo_no_key
    jp demo_scan_row
demo_alien_found:
    ld a,(demo_target)
    dec a
    ld c,a
    ld b,3

; Choose a firing lane within the selected target's hitbox. Prefer a
; clear path through both bunker rows; if all are blocked, fire through
; the nearest destructible bunker. Score = distance + 64 if blocked.
demo_aim_range:
    ld a,(px)
    ld d,a
    ld e,255
demo_aim_loop:
    ld a,c
    or a
    jp z,demo_aim_next
    cp 62
    jp nc,demo_aim_next
    sub d
    jp nc,demo_aim_dist
    ld a,d
    sub c
demo_aim_dist:
    push bc
    push de
    ld b,a
    ld e,c
    inc e
    ld d,0
    ld hl,shield
    add hl,de
    ld a,(hl)
    cp 32
    jp nz,demo_aim_blocked
    ld hl,shield+64
    add hl,de
    ld a,(hl)
    cp 32
    jp z,demo_aim_score
demo_aim_blocked:
    ld a,b
    add a,64
    ld b,a
demo_aim_score:
    ld a,b
    pop de
    pop bc
    cp e
    jp nc,demo_aim_next
    ld e,a
    ld a,c
    ld (demo_target),a
demo_aim_next:
    inc c
    djnz demo_aim_loop
    ld a,e
    cp 255
    jp z,demo_no_key
    ld a,(demo_target)
    ld b,a
    ld a,(px)
    cp b
    jp c,demo_right
    jp nz,demo_left
    ld a,(shoty)
    or a
    jp nz,demo_no_key
    ld a,(fireheld)
    or a
    jp nz,demo_no_key
    ld a,128
    ret
demo_no_key:
    xor a
    ret
demo_right:
    ld a,64
    ret
demo_left:
    ld a,32
    ret
; Title music uses absolute LDOS tick deadlines. No disk reads or busy waits
; on the UART; each record is (tick, byte count, full MIDI messages).

; ==========================================================================
; 03 / EMBEDDED TITLE MUSIC
; ==========================================================================
; Entry: MIDI enabled and title screen visible. Initialise once; the
; foreground menu loop services scheduled MIDI without blocking for eight
; seconds. Natural completion closes the session and starts the idle timer.
title_intro:
    ld a,1
    ld (introactive),a
    ld hl,intro25
    ld b,200
    ld a,(musicrate)
    cp 5
    jp z,intro_clock
    ld hl,intro30
    ld b,240
intro_clock:
    ld (introptr),hl
    ld a,b
    ld (introlimit),a
    ld a,(0x4288)
    ld (introstart),a
    ret

; Pump a single byte and, if due, enqueue one complete timestamped batch.
; Return to the menu on every pass so ENTER/CLEAR/SPACE/BREAK stay live.
intro_loop:
    ld a,(introactive)
    or a
    ret z
    call midi_pump
    ld a,(0x4288)
    ld b,a
    ld a,(introstart)
    ld c,a
    ld a,b
    sub c
    ld b,a
    ld a,(introlimit)
    cp b
    jp z,intro_finish
    jp c,intro_finish
    ld a,(qcount)
    or a
    ret nz
    ld hl,(introptr)
    ld a,b
    cp (hl)
    ret c
    inc hl
    ld a,(hl)
    or a
    jp z,intro_finish
    ld (qcount),a
    ld c,a
    ld b,0
    inc hl
    ld de,queue
    ldir
    ld (introptr),hl
    ret

intro_finish:
    call midi_stop
    xor a
    ld (introactive),a
    ld (midi),a
    jp menu_timer_reset
; Release all used GM channels before changing score or exiting.
intro_cleanup:
    call intro_flush
    jp nz,intro_fault
    ld hl,cleanup_midi
    ld a,57
    call queue_copy
    call intro_flush
    ret z
intro_fault:
    xor a
    ld (midi),a
    ld (qcount),a
    ld (qpos),a
    ret

; Bounded foreground polling helper. Return Z if queue drained; NZ if
; 8192 pump attempts expire. BC is saved around midi_pump, which itself
; preserves BC. This is an iteration limit, not a measured time interval.
intro_flush:
    ld bc,8192
intro_flush_loop:
    push bc
    call midi_pump
    pop bc
    ld a,(qcount)
    or a
    ret z
    dec bc
    ld a,b
    or c
    jp nz,intro_flush_loop
    ld a,1
    or a
    ret

; ==========================================================================
; 04 / WAVE SETUP AND FRAME SCHEDULER
; ==========================================================================
; Initialise 35 aliens (five rows, seven columns), four two-row bunkers,
; player and projectiles. Formation starts at character (5,2) and uses
; five-pixel vertical spacing. UFO state is reset for each wave.
newwave:
    ld hl,aliens
    ld b,35
    ld a,1
init_alien:
    ld (hl),a
    inc hl
    djnz init_alien
    ld a,35
    ld (alive),a
    ld a,5
    ld (ax),a
    ld a,12
    ld (alienwait),a
    ld a,2
    ld (ay),a
    ld a,1
    ld (direction),a
    ld a,31
    ld (px),a
    ld a,20
    ld (bombwait),a
    ld a,100
    ld (ufowait),a
    xor a
    ld (ufox),a
    ld (anim),a
    ld (shoty),a
    ld (bomby),a
    ld (bombphase),a
    ld (fireheld),a
    ld (effect),a
    ld (cooldown),a
    ld hl,shield
    ld b,128
shield_clear:
    ld (hl),32
    inc hl
    djnz shield_clear
    ld hl,shield+5
    call make_shield
    ld hl,shield+21
    call make_shield
    ld hl,shield+37
    call make_shield
    ld hl,shield+53
    call make_shield
    call render
    ld a,5
    ld (effect),a
    ld a,(musiclive)
    or a
    jp nz,wave_clock_ready
    ld a,(0x4288)
    ld (musicclock),a
    ld a,1
    ld (musiclive),a
wave_clock_ready:
    ld a,(0x4288)
    ld (lasttick),a

; Wait for a change in TIMER$ while servicing one queued UART byte per pass.
; BREAK remains responsive during the wait. Run one update per observed tick;
; no catch-up for missed ticks. render also resolves player/alien collisions.
; If lives reach zero or formation base row reaches 7, end the game.
; If alive reaches zero, increment wave and initialise the next formation.
frame_wait:
    call music_service
    ld a,(0x3840)
    bit 2,a
    jp nz,quit
    bit 1,a
    jp nz,demo_end
    ld a,(demo)
    or a
    jp z,frame_clock
    ld a,(0x3840)
    call demo_cancel
    jp nz,demo_end
frame_clock:
    ld a,(0x4288)
    ld b,a
    ld a,(lasttick)
    cp b
    jp z,frame_wait
    ld a,b
    ld (lasttick),a
    ld a,(demo)
    or a
    jp z,frame_play
    ld hl,(demoticks)
    dec hl
    ld (demoticks),hl
    ld a,h
    or l
    jp z,demo_end
frame_play:
    call player
    call advance_shot
    call music_service
    call advance_aliens
    ld a,(ay)
    cp 7
    jp nc,gameover
    call advance_bomb
    call advance_ufo
    call music_service
    call render
    call music_service
    call effect_play
    call music_service
    ld a,(lives)
    or a
    jp z,gameover
    ld a,(alive)
    or a
    jp nz,frame_wait
    ld a,(wave)
    inc a
    ld (wave),a
    jp newwave

; Copy six-cell upper and lower bunker silhouettes from original artwork.
; Bunker widths are 12 pixels; central notch in lower row. Each row is
; independently destructible at character-cell granularity.
make_shield:
    push hl
    ld d,h
    ld e,l
    ld hl,bunker_top
    ld bc,6
    ldir
    pop hl
    ld de,64
    add hl,de
    ld d,h
    ld e,l
    ld hl,bunker_bottom
    ld bc,6
    ldir
    ret

; Resolve a projectile against either shield row. A=projectile row,
; E=column, D=0. Return Z if no shield; NZ if a block was destroyed.
shield_hit:
    cp 11
    jp z,shield_top_hit
    cp 12
    jp nz,shield_miss
    ld hl,shield+64
    jp shield_lookup
shield_top_hit:
    ld hl,shield
shield_lookup:
    add hl,de
    ld a,(hl)
    cp 32
    ret z
    ld (hl),32
    ret
shield_miss:
    xor a
    ret

; ==========================================================================
; 05 / PLAYER AND PROJECTILES
; ==========================================================================
; Read active-high keyboard bits into B. Move one character per update;
; LEFT takes priority over RIGHT. px is left edge of a three-cell cannon
; (allowed 1..61). Fire is edge-triggered through fireheld, not auto-repeat.
; Only one laser at a time. shoty=0 means inactive.
player:
    ld a,(demo)
    or a
    jp z,player_keyboard
    call demo_keys
    jp player_input
player_keyboard:
    ld a,(0x3840)
player_input:
    ld b,a
    bit 5,b
    jp z,move_right
    ld a,(px)
    cp 1
    jp z,fire
    dec a
    ld (px),a
    jp fire
move_right:
    bit 6,b
    jp z,fire
    ld a,(px)
    cp 61
    jp z,fire
    inc a
    ld (px),a
fire:
    bit 7,b
    jp nz,fire_pressed
    xor a
    ld (fireheld),a
    ret

; Latch the key even if a shot already exists; release SPACE before firing
; again. Spawn at cannon centre (px+1), row 14. The next routine moves it
; up immediately; request effect 1 (laser chirp).
fire_pressed:
    ld a,(fireheld)
    or a
    ret nz
    ld a,1
    ld (fireheld),a
    ld a,(shoty)
    or a
    ret nz
    ld a,(px)
    inc a
    ld (shotx),a
    ld a,14
    ld (shoty),a
    ld a,1
    ld (effect),a
    ret

; Move active laser one character row. Bunkers absorb shots in either
; of their two rows. Formation and UFO collisions are resolved by render.
advance_shot:
    ld a,(shoty)
    or a
    ret z
    dec a
    ld (shoty),a
    ld b,a
    ld a,(shotx)
    ld e,a
    ld d,0
    ld a,b
    call shield_hit
    ret z
    xor a
    ld (shoty),a
    ret

; ==========================================================================
; 06 / ALIEN FORMATION
; ==========================================================================
; Move formation one character (two pixels) per step, seven columns
; spaced seven characters (14 pixels) apart. A separate animation flag
; toggles every movement, not only at direction reversal. Speed increases
; as population falls. Fixed base bounds 1..19 keep all sprites on screen.
advance_aliens:
    ld hl,alienwait
    dec (hl)
    ret nz
    ld a,(anim)
    xor 1
    ld (anim),a
    ld a,(alive)
    cp 28
    ld b,12
    jp nc,alien_speed
    cp 21
    ld b,9
    jp nc,alien_speed
    cp 14
    ld b,6
    jp nc,alien_speed
    cp 7
    ld b,4
    jp nc,alien_speed
    ld b,2
alien_speed:
    ld a,(wave)
    cp 2
    jp c,speed_set
    dec b
speed_set:
    ld a,b
    ld (alienwait),a
    ld a,(direction)
    or a
    jp z,left_step
    ld a,(ax)
    cp 19
    jp z,drop_left
    inc a
    ld (ax),a
    ret
left_step:
    ld a,(ax)
    cp 1
    jp z,drop_right
    dec a
    ld (ax),a
    ret
drop_left:
    xor a
    ld (direction),a
    jp drop
drop_right:
    ld a,1
    ld (direction),a
drop:
    ld hl,ay
    inc (hl)
    ret

; Mystery saucer traverses the top lane, one cell per game tick. It is
; independent of formation and shield collisions. 0 = not visible.
advance_ufo:
    ld a,(ufox)
    or a
    jp nz,ufo_move
    ld hl,ufowait
    dec (hl)
    ret nz
    ld a,1
    ld (ufox),a
    ret
ufo_move:
    inc a
    cp 61
    jp nc,ufo_reset
    ld (ufox),a
    ret
ufo_reset:
    xor a
    ld (ufox),a
    ld a,180
    ld (ufowait),a
    ret

; One enemy bomb at a time. Launch position chosen by render (a live alien).

; ==========================================================================
; 07 / ENEMY BOMB AND DAMAGE
; ==========================================================================
; Reduce invulnerability cooldown each update. At most one bomb active;
; bomby=0 means none. An idle bomb waits 20 ticks, then starts below the
; launch candidate recorded by the previous render. Active bombs advance
; one row per three updates.
advance_bomb:
    ld a,(cooldown)
    or a
    jp z,bomb_active
    dec a
    ld (cooldown),a
bomb_active:
    ld a,(bomby)
    or a
    jp nz,bomb_move
    ld hl,bombwait
    dec (hl)
    ret nz
    ld a,20
    ld (bombwait),a
    ld a,(launchy)
    or a
    ret z
    inc a
    ld (bomby),a
    ld a,(launchx)
    ld (bombx),a
    ld a,(bomby)
    cp 14
    jp nc,bomb_hit
    xor a
    ld (bombphase),a
    ld a,(bombx)
    ld e,a
    ld d,0
    ld a,(bomby)
    call shield_hit
    ret z
    xor a
    ld (bomby),a
    ret

; Bomb advances every third update; shield tests cover both rows.
bomb_move:
    ld hl,bombphase
    inc (hl)
    ld a,(hl)
    cp 3
    ret c
    ld (hl),0
    ld hl,bomby
    inc (hl)
    ld a,(hl)
    cp 14
    jp z,bomb_hit
    ld b,a
    ld a,(bombx)
    ld e,a
    ld d,0
    ld a,b
    call shield_hit
    ret z
    xor a
    ld (bomby),a
    ret


; Unsigned (bombx - px) < 3 is the cannon collision test. On hit, reduce
; lives, request damage effect 3 and set 30-tick invulnerability. The
; cooldown also controls the flashing player sprite in render.
bomb_hit:
    xor a
    ld (bomby),a
    ld a,(cooldown)
    or a
    ret nz
    ld a,(px)
    ld b,a
    ld a,(bombx)
    sub b
    cp 3
    ret nc
    ld hl,lives
    dec (hl)
    ld a,3
    ld (effect),a
    ld a,30
    ld (cooldown),a
    ret
; Buffer address from row B, column C. Clobbers DE, HL; preserves BC.

; ==========================================================================
; 08 / GRAPHICS PRIMITIVES
; ==========================================================================
; Input B=row 0..15, C=column 0..63. Output HL=screen+B*64+C.
; Preserves BC and A; clobbers DE and flags. No coordinate bounds check.
; Uses six 16-bit doublings to multiply by 64.
cell:
    ld l,b
    ld h,0
    add hl,hl
    add hl,hl
    add hl,hl
    add hl,hl
    add hl,hl
    add hl,hl
    ld e,c
    ld d,0
    add hl,de
    ld de,screen
    add hl,de
    ret

; Fill entire back buffer with ASCII 32 using 16 unrolled stores per pass.
; 64 iterations; preserves A, clobbers BC/HL and flags (DE unchanged).
; Avoids 1023 repeated LDIR transfers and never borrows the stack pointer.
blank:
    ld c,a
    ld a,32
    ld hl,screen
    ld b,64
blank_block:
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    ld (hl),a
    inc hl
    djnz blank_block
    ld a,c
    ret

; Full 1024-byte back-buffer blit: 32 LDI instructions per block.
; LDI sets P/V if BC remains nonzero; final JP PE repeats until BC=0.
; No interrupt masking or stack tricks. A preserved, BC/DE/HL clobbered.
present:
    ld hl,screen
    ld de,0x3c00
    ld bc,1024
present_block:
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    ldi
    jp pe,present_block
    ret

; Input HL=zero-terminated string, DE=destination buffer address.
; Copy bytes up to (not including) the terminator. On return HL points
; to terminator, DE to next free cell, A=0, Z set. No bounds check.
text:
    ld a,(hl)
    or a
    ret z
    ld (de),a
    inc hl
    inc de
    jp text

; ==========================================================================
; 09 / FRAME COMPOSITION AND COLLISIONS
; ==========================================================================
; Draw HUD, two rows of shields, 35 aliens, mystery ship and projectiles.
; Each alien uses original 6x3-pixel art. Its Y position is 5 pixels per
; row: table offsets [0,1,3,5,6], phases [0,2,1,0,2]. Each packed sprite
; has 3 cells in the first row and 3 in the second (space mask = skip).
; Collision is approximate character-cell bounding boxes, not pixel-perfect.
render:
    call blank
    ld hl,hud
    ld de,screen+1
    call text
    ld hl,score
    ld de,screen+7
    ld bc,4
    ldir
    ld hl,hiscore
    ld de,screen+16
    ld bc,4
    ldir
    ld a,(lives)
    add a,48
    ld (screen+28),a
    ld a,(wave)
    and 15
    cp 10
    jp c,wave_digit
    add a,7
wave_digit:
    add a,48
    ld (screen+36),a
    ld a,(demo)
    or a
    jp z,render_shields
    ld hl,demohud
    ld de,screen+39
    call text
render_shields:
    ld hl,shield
    ld de,screen+704
    ld bc,128
    ldir
    xor a
    ld (launchy),a
    ld (rowindex),a
    ld hl,aliens
    ld (flagptr),hl
row_loop:
    ; Service between formation rows, with no live register dependencies.
    ld a,(musiclive)
    or a
    jp z,row_audio_done
    call music_service
row_audio_done:
    ld a,(rowindex)
    ld e,a
    ld d,0
    ld hl,row_offsets
    add hl,de
    ld b,(hl)
    ld a,(ay)
    add a,b
    ld (rowy),a
    ld hl,row_phases
    add hl,de
    ld a,(hl)
    ld (phase),a
    ld a,(rowindex)
    ld e,a
    ld d,0
    ld hl,sprite_rows
    add hl,de
    ld a,(hl)
    ld b,a
    ld a,(anim)
    or a
    jp z,sprite_phase
    ld a,b
    add a,3
    ld b,a
sprite_phase:
    ld a,(phase)
    add a,b
    add a,a
    ld e,a
    ld d,0
    ld hl,sprite_ptrs
    add hl,de
    ld e,(hl)
    inc hl
    ld d,(hl)
    ld hl,row_sprite
    ld (hl),e
    inc hl
    ld (hl),d
    ld a,(ax)
    ld (colx),a
    ld c,a
    ld a,(rowy)
    ld b,a
    call cell
    ld (row_dest),hl
    ; Shot can only intersect this row if its Y matches an occupied row.
    ; Cache the result, avoiding repeated Y comparisons for seven aliens.
    xor a
    ld (row_shot),a
    ld a,(shoty)
    or a
    jp z,row_ready
    ld b,a
    ld a,(rowy)
    cp b
    jp z,row_shot_match
    ld a,(phase)
    or a
    jp z,row_ready
    ld a,(rowy)
    inc a
    cp b
    jp nz,row_ready
row_shot_match:
    ld a,1
    ld (row_shot),a
row_ready:
    ld a,7
    ld (colleft),a
alien_loop:
    ld hl,(flagptr)
    ld a,(hl)
    or a
    jp z,next_alien
    ld a,(row_shot)
    or a
    jp z,draw_alien
check_alien_x:
    ld a,(colx)
    ld b,a
    ld a,(shotx)
    sub b
    cp 3
    jp nc,draw_alien
    ld (hl),0
    xor a
    ld (shoty),a
    ld (row_shot),a  ; One projectile can destroy only one alien.
    ld hl,alive
    dec (hl)
    ld a,2
    ld (effect),a
    ld a,(rowindex)
    ld e,a
    ld d,0
    ld hl,point_table
    add hl,de
    ld a,(hl)
    call score_add
    jp next_alien

; The row loop caches a packed sprite pointer once per row, selected
; by row type, animation frame and fractional vertical phase.
draw_alien:
    ld de,(row_sprite)
    ld hl,(row_dest)
    call draw_sprite

; Use bottom occupied sprite row as candidate bomb origin. Prefer
; an alien to the left of the player; retain the first as fallback.
launch_candidate:
    ld a,(launchy)
    or a
    jp z,save_launch
    ld a,(colx)
    ld c,a
    ld a,(px)
    cp c
    jp c,next_alien
save_launch:
    ld a,(rowy)
    ld b,a
    ld a,(phase)
    or a
    jp z,save_launch_row
    inc b
save_launch_row:
    ld a,b
    ld (launchy),a
    ld a,(colx)
    inc a
    ld (launchx),a
next_alien:
    ld hl,(flagptr)
    inc hl
    ld (flagptr),hl
    ld hl,(row_dest)
    ld de,7
    add hl,de
    ld (row_dest),hl
    ld a,(colx)
    add a,7
    ld (colx),a
    ld hl,colleft
    dec (hl)
    jp nz,alien_loop
    ld hl,rowindex
    inc (hl)
    ld a,(hl)
    cp 5
    jp nz,row_loop
    call render_ufo
    ld a,(shoty)
    or a
    jp z,render_bomb
    ld b,a
    ld a,(shotx)
    ld c,a
    call cell
    ld (hl),149
    jp render_bomb

; Merge packed masks into existing buffer; preserve shield overlap semantics.
; Input HL=destination, DE=6-byte mask; phase is current row's phase.
; Phase 0 has no second-row pixels (all such masks end in 32,32,32).
; Unroll each three-cell line to remove DJNZ loop overhead.
; Clobbers AF,BC,DE,HL. Only called by draw_alien.
draw_sprite:
    ld a,(rowy)
    cp 10
    jp c,sprite_fast
    call sprite_line
    ld a,(phase)
    or a
    ret z
    push de
    ld de,61
    add hl,de
    pop de
    jp sprite_line
sprite_line:
    ld a,(de)
    cp 32
    jp z,sprite_skip0
    ld c,a
    ld a,(hl)
    cp 32
    jp nz,sprite_merge0
    ld a,128
sprite_merge0:
    or c
    ld (hl),a
sprite_skip0:
    inc hl
    inc de
    ld a,(de)
    cp 32
    jp z,sprite_skip1
    ld c,a
    ld a,(hl)
    cp 32
    jp nz,sprite_merge1
    ld a,128
sprite_merge1:
    or c
    ld (hl),a
sprite_skip1:
    inc hl
    inc de
    ld a,(de)
    cp 32
    jp z,sprite_skip2
    ld c,a
    ld a,(hl)
    cp 32
    jp nz,sprite_merge2
    ld a,128
sprite_merge2:
    or c
    ld (hl),a
sprite_skip2:
    inc hl
    inc de
    ret

; Fast path: row < 10, both rows are clear of bunkers (rows 11/12).
; The formation geometry gives each alien exclusive character cells.
; Direct copy of space-padded masks is equivalent to the OR merge.
; HL=destination, DE=source on entry; swap for LDI. No live BC value.
sprite_fast:
    ex de,hl
    ldi
    ldi
    ldi
    ld a,(phase)
    or a
    ret z
    ex de,hl
    ld bc,61
    add hl,bc
    ex de,hl
    ldi
    ldi
    ldi
    ret

; Mystery ship on row 1. Award 500 points if the laser hits its four-cell
; bounding box. The ship art is original. Use a distinct large explosion.
render_ufo:
    ld a,(ufox)
    or a
    ret z
    ld c,a
    ld a,(shoty)
    cp 1
    jp nz,ufo_draw
    ld a,(shotx)
    sub c
    cp 4
    jp nc,ufo_draw
    xor a
    ld (shoty),a
    call ufo_reset
    ld a,4
    ld (effect),a
    ld b,5
ufo_bonus:
    push bc
    ld a,100
    call score_add
    pop bc
    djnz ufo_bonus
    ret
ufo_draw:
    ld b,1
    call cell
    ld (hl),148
    inc hl
    ld (hl),191
    inc hl
    ld (hl),191
    inc hl
    ld (hl),168
    ret

; Draw projectiles after formation; laser 149, bomb 168. Active sprites
; use row nonzero. Player at row 14 uses three codes 176,189,176; hide it
; when cooldown bit 1 is set. Floor row 15 is a thin line, code 131.
render_bomb:
    ld a,(bomby)
    or a
    jp z,render_player
    ld b,a
    ld a,(bombx)
    ld c,a
    call cell
    ld (hl),168
render_player:
    ld a,(cooldown)
    bit 1,a
    jp nz,render_floor
    ld b,14
    ld a,(px)
    ld c,a
    call cell
    ld (hl),176
    inc hl
    ld (hl),189
    inc hl
    ld (hl),176
render_floor:
    ld hl,screen+960
    ld b,64
floor_loop:
    ld (hl),131
    inc hl
    djnz floor_loop
    jp present

; A=points (1..100). Add to four ASCII decimal digits directly.
; Convert each sum into a digit and carry by subtracting ten at most
; ten times on the units digit and at most once on later digits.
; Discard carry beyond thousands (same 10000 wrap as v0.4).
; Update high score after the addition; retain the five separate 100-point
; additions for UFO hits so high-score behavior across wrap is unchanged.
score_add:
    ld hl,score+3
    ld b,4
score_digit:
    add a,(hl)
    sub 48
    ld c,0
score_reduce:
    cp 10
    jp c,score_store
    sub 10
    inc c
    jp score_reduce
score_store:
    add a,48
    ld (hl),a
    ld a,c
    or a
    jp z,score_done
    dec hl
    djnz score_digit
score_done:
    ld a,(demo)
    or a
    ret nz                    ; Demo scores never enter session high score.
    ld hl,score
    ld de,hiscore
    ld b,4
hi_compare:
    ld a,(de)
    cp (hl)
    jp c,hi_replace
    ret nz
    inc hl
    inc de
    djnz hi_compare
    ret
hi_replace:
    ld hl,score
    ld de,hiscore
    ld bc,4
    ldir
    ret

; ==========================================================================
; 10 / NON-BLOCKING GM SOUND EFFECTS
; ==========================================================================
effect_play:
    ; All effects are serviced by the independent timer below.
    ret

; Pending effects: 1 laser, 2 alien, 3 damage, 4 UFO hit, 5 wave, 6 ending.
; A new event may replace an active one only at equal/higher priority.
; Each script record = delay in LDOS ticks, byte count, complete messages.
; Delay values are in 30 Hz ticks (25 Hz playback is slightly slower).
fx_service:
    ld a,(effect)
    or a
    jp z,fx_continue
    ld b,a
    ld a,(fxactive)
    cp 5
    jp z,fx_accept
    cp b
    jp c,fx_accept
    jp z,fx_accept
    xor a
    ld (effect),a
    jp fx_continue
fx_accept:
    ld a,b
    ld (fxactive),a
    dec a
    add a,a
    ld e,a
    ld d,0
    ld hl,fx_table
    add hl,de
    ld e,(hl)
    inc hl
    ld d,(hl)
    ld (fxptr),de
    xor a
    ld (effect),a
    ld (fxwait),a
    ; Clear only effect channels, not music or the separate UFO voice.
    ld hl,fx_clear
    ld a,17
    jp queue_copy
fx_continue:
    ld a,(fxactive)
    or a
    ret z
    ld a,(fxwait)
    or a
    jp z,fx_next
    dec a
    ld (fxwait),a
    ret nz
fx_next:
    ld hl,(fxptr)
    ld a,(hl)
    ld (fxwait),a
    inc hl
    ld a,(hl)
    inc hl
    or a
    jp z,fx_done
    ld c,a
    ld b,0
    push bc
    push hl
    add hl,bc
    ld (fxptr),hl
    pop hl
    pop bc
    ld a,c
    jp queue_copy
fx_done:
    xor a
    ld (fxactive),a
    ret

; UFO sound: isolated channel 7, repeating pitch modulation while visible.
ufo_service:
    ld a,(ufox)
    or a
    jp nz,ufo_sound_on
    ld a,(ufoaudio)
    or a
    ret z
    xor a
    ld (ufoaudio),a
    ld hl,ufo_off
    ld a,6
    jp queue_copy
ufo_sound_on:
    ld a,(ufoaudio)
    or a
    jp nz,ufo_mod
    inc a
    ld (ufoaudio),a
    xor a
    ld (ufophase),a
    ld hl,ufo_on
    ld a,6
    jp queue_copy
ufo_mod:
    ld hl,ufophase
    inc (hl)
    ld a,(hl)
    and 3
    ret nz
    ld a,(hl)
    and 4
    ld hl,ufo_bend_low
    jp z,ufo_mod_send
    ld hl,ufo_bend_high
ufo_mod_send:
    ld a,3
    jp queue_copy

; Queue producer: only when empty; A=length (1..64), HL=source.
queue_copy:
    ld c,a
    ld b,0
    ld de,queue
    ldir
    ld (qcount),a
    ret

; MIDI queue: send only if transmitter ready; never wait in gameplay.
; 24 MIDI bytes per beat.

; ==========================================================================
; 11 / NON-BLOCKING RS-232 MIDI QUEUE
; ==========================================================================
; If qcount=0, return immediately. Otherwise poll EA bit 6 once; if not
; ready, return without changing state. Send queue[qpos] to EB, increment
; qpos and decrement qcount. Reset qpos to zero after the final byte.
; Single pending batch; producers require qcount=0; capacity 64 bytes. Clobbers AF/DE/HL, preserves BC.
; No parsing, ASCII conversion or line endings: full binary MIDI status
; bytes are transmitted. The external bridge handles MIDI baud conversion.
midi_pump:
    ld a,(qcount)
    or a
    ret z
    in a,(0xea)
    and 64
    ret z
    ld a,(qpos)
    ld e,a
    ld d,0
    ld hl,queue
    add hl,de
    ld a,(hl)
    out (0xeb),a
    ld hl,qpos
    inc (hl)
    ld hl,qcount
    dec (hl)
    ret nz
    xor a
    ld (qpos),a
    ret

; Foreground audio service: independent of game update count. Safe only
; between routines: AF/BC/DE/HL are volatile. No waiting for UART.
music_service:
    ld a,(midi)
    or a
    ret z
    call midi_pump
    ; Consume at most one elapsed clock tick per call, and never overwrite
    ; a pending batch. Repeated calls catch up on ticks missed by rendering.
music_tick:
    ld a,(midi)
    or a
    ret z
    ld a,(qcount)
    or a
    ret nz
    ld a,(musicclock)
    ld b,a
    ld a,(0x4288)
    cp b
    ret z
    ; Increment the logical clock, rather than replacing it with 'now'.
    ; Unsigned byte wrap is intentional (service must occur within 256 ticks).
    ld hl,musicclock
    inc (hl)
    call fx_service
    ld a,(qcount)
    or a
    jp nz,music_count
    call ufo_service
music_count:
    ld a,(ending)
    or a
    ret nz
    ld a,(musicwait)
    or a
    jp z,music_ready
    dec a
    ld (musicwait),a
    ret nz
music_ready:
    ld a,(qcount)
    or a
    ret nz
    jp music_due

; Four independent GM channels; pitch pairs retain the original motif.
; Publish complete 24-byte batch only after all bytes are written.
music_due:
    call music_interval
    ld (musicwait),a
    ld a,(musicindex)
    ld e,a
    ld d,0
    ld hl,bassline
    add hl,de
    ld b,(hl)
    ld hl,leadline
    add hl,de
    ld c,(hl)
    ld hl,queue
    ld (hl),128
    inc hl
    ld a,(oldbass)
    ld (hl),a
    inc hl
    ld (hl),0
    inc hl
    ld (hl),129
    inc hl
    ld a,(oldupper)
    ld (hl),a
    inc hl
    ld (hl),0
    inc hl
    ld (hl),130
    inc hl
    ld a,(oldbass)
    add a,12
    ld (hl),a
    inc hl
    ld (hl),0
    inc hl
    ld (hl),131
    inc hl
    ld a,(oldupper)
    sub 12
    and 127
    ld (hl),a
    inc hl
    ld (hl),0
    inc hl
    ld (hl),144
    inc hl
    ld (hl),b
    inc hl
    ld (hl),80
    inc hl
    ld (hl),145
    inc hl
    ld (hl),c
    inc hl
    ld (hl),68
    inc hl
    ld (hl),146
    inc hl
    ld a,b
    add a,12
    ld (hl),a
    inc hl
    ld (hl),48
    inc hl
    ld (hl),147
    inc hl
    ld a,c
    sub 12
    ld (hl),a
    inc hl
    ld (hl),45
    ld a,b
    ld (oldbass),a
    ld a,c
    ld (oldupper),a
    ld a,(musicindex)
    inc a
    and 15
    ld (musicindex),a
    ld a,24
    ld (qcount),a
    ret
; Adaptive soundtrack: ay=2 starts a wave; ay=6 is the last playable
; depth before game over at ay=7. Clamp for defensive use and tests.
; 25/30 Hz tables approximate the same rising pulse rate. A new wave
; restores normal tempo at the next beat without resetting melody phase.
; Output A=interval (2..6 ticks). Clobbers AF/DE/HL, no UART side effects.
music_interval:
    ld a,(ay)
    cp 2
    jp nc,tempo_min_ok
    ld a,2
tempo_min_ok:
    cp 7
    jp c,tempo_max_ok
    ld a,6
tempo_max_ok:
    sub 2
    ld e,a
    ld d,0
    ld hl,tempo25
    ld a,(musicrate)
    cp 5
    jp z,tempo_lookup
    ld hl,tempo30
tempo_lookup:
    add hl,de
    ld a,(hl)
    ret

; Drain pending data and send pedal off + All Notes Off on exit.
; Bounded polling; no serial hardware cannot trap the game.

; ==========================================================================
; 12 / AUDIO CLEANUP AND EXIT
; ==========================================================================
; Bounded drain, pedal release and All Sound Off on all used channels.
midi_stop:
    ld a,(midi)
    or a
    ret z
    call intro_flush
    jp nz,live_close
    ld hl,cleanup_midi
    ld a,57
    call queue_copy
    call intro_flush
live_close:
    xor a
    ld (qpos),a
    ld a,0xf4
    ld (queue),a
    ld a,1
    ld (qcount),a
    jp intro_flush

; Stop music, display score, and play the descending GM game-over cue. ENTER returns to the title, BREAK exits; no disk score saving.
gameover:
    ld a,(demo)
    or a
    jp nz,demo_end
    ld a,(midi)
    or a
    jp z,over_screen
    call intro_cleanup
    ld a,1
    ld (ending),a
    xor a
    ld (ufox),a
    ld (ufoaudio),a
    ld (fxactive),a
    ld a,6
    ld (effect),a
    ld a,(0x4288)
    ld (musicclock),a
over_screen:
    call blank
    ld hl,overmsg
    ld de,screen+339
    call text
    ld hl,scoremsg
    ld de,screen+467
    call text
    ld hl,score
    ld de,screen+479
    ld bc,4
    ldir
    ld hl,againmsg
    ld de,screen+585
    call text
    call present
again:
    call music_service
    ld a,(effect)
    ld b,a
    ld a,(fxactive)
    or b
    jp nz,again_keys
    ld a,(qcount)
    or a
    jp nz,again_keys
    call midi_stop
    xor a
    ld (midi),a
again_keys:
    ld a,(0x3840)
    bit 2,a
    jp nz,quit
    bit 1,a
    jp nz,demo_end
    bit 0,a
    jp z,again
    jp demo_end

; Attempt MIDI cleanup, clear physical video
; RAM, restore caller SP, jump to LDOS 402D. Does not restore the previous
; screen contents or UART configuration.
quit:
    call midi_stop
    xor a
    ld hl,0x3c00
    ld (hl),32
    ld de,0x3c01
    ld bc,1023
    ldir
    ld sp,(savedsp)
    jp 0x402d
; Strings (zero terminated)

; ==========================================================================
; 13 / CONSTANTS AND EMBEDDED MUSIC
; ==========================================================================
; Text strings are ASCII with a zero terminator. Offsets used by text
; callers are measured in character cells, not pixels.
title: db "S T A R   S I E G E",0
pointsmsg: db "25 / 20 / 10   MYSTERY 500",0
help1: db "LEFT / RIGHT = MOVE   SPACE = FIRE",0
help2: db "2/3 SELECT LDOS 25/30HZ",0
help3: db "ENTER / CLEAR = PLAY GAME",0
help4: db "IN GAME: CLEAR = MENU  BREAK = QUIT",0
demomsg: db "SPACE = DEMO / AUTO AFTER MUSIC + 6 SEC",0
demohud: db "DEMO - KEY FOR MENU",0
; 19 characters plus terminator each; show_audio_mode relies on stride 20.
raw25msg: db "GM   25HZ          ",0
raw30msg: db "GM   30HZ          ",0
hud: db "SCORE:0000  HI:0000  LIVES:0  WAVE:0",0
overmsg: db "G A M E   O V E R",0
scoremsg: db "FINAL SCORE:",0
againmsg: db "ENTER / CLEAR = MENU   BREAK = EXIT",0
; Original ostinato, now voiced independently on GM channels 1-4.
; Original six-pixel-wide, three-pixel-high sprite artwork.
row_offsets: db 0,1,3,5,6
row_phases: db 0,2,1,0,2
sprite_rows: db 0,6,6,12,12
point_table: db 25,20,20,10,10
bunker_top: db 188,191,191,191,191,188
bunker_bottom: db 191,191,131,131,191,191
sprite_ptrs:
    dw art0_0,art0_1,art0_2
    dw art1_0,art1_1,art1_2
    dw art2_0,art2_1,art2_2
    dw art3_0,art3_1,art3_2
    dw art4_0,art4_1,art4_2
    dw art5_0,art5_1,art5_2
art0_0: db 152,191,164,32,32,32
art0_1: db 160,188,144,129,131,130
art0_2: db 32,176,32,134,143,137
art1_0: db 172,143,156,32,32,32
art1_1: db 176,188,176,130,32,129
art1_2: db 32,176,32,139,131,135
art2_0: db 173,188,158,32,32,32
art2_1: db 180,176,184,130,131,129
art2_2: db 144,32,160,139,143,135
art3_0: db 158,140,173,32,32,32
art3_1: db 184,176,180,129,32,130
art3_2: db 160,32,144,135,131,139
art4_0: db 150,143,169,32,32,32
art4_1: db 152,188,164,129,32,130
art4_2: db 160,176,144,133,131,138
art5_0: db 174,131,157,32,32,32
art5_1: db 184,140,180,130,32,129
art5_2: db 160,176,144,139,32,135

tempo25: db 5,4,3,3,2          ; Formation ay=2..6; 200..80 ms.
tempo30: db 6,5,4,3,2          ; Formation ay=2..6; 200..67 ms.
bassline: db 36,36,43,36,39,39,46,39,41,41,48,41,38,38,45,38
leadline: db 67,72,70,74,70,75,74,77,72,77,75,79,69,74,72,67

gm_open: db 88,240,126,127,9,1,247
setup_midi: db 192,38,193,62,194,81,195,90,196,80,197,127,198,103,199,55
cleanup_midi: db 176,64,0,176,120,0,177,64,0,177,120,0,178,64,0,178,120,0,179,64,0,179,120,0,180,64,0,180,120,0,181,64,0,181,120,0,182,64,0,182,120,0,183,64,0,183,120,0,185,64,0,185,120,0,230,0,64
fx_clear: db 180,120,0,181,120,0,183,120,0,185,120,0,199,55,228,0,64
fx_table: dw fx_laser,fx_alien,fx_damage,fx_ufo,fx_wave,fx_over
fx_laser:
    db 1,6,228,0,64,148,88,110
    db 1,3,228,0,32
    db 1,3,228,0,0
    db 1,6,132,88,0,228,0,64
    db 0,0
fx_alien:
    db 2,6,149,43,105,153,40,105
    db 3,6,133,43,0,137,40,0
    db 0,0
fx_damage:
    db 3,9,149,36,127,153,36,120,151,48,110
    db 5,9,133,36,0,137,36,0,135,48,0
    db 0,0
fx_ufo:
    db 3,9,149,55,120,153,49,115,151,72,105
    db 4,9,133,55,0,137,49,0,135,72,0
    db 0,0
fx_wave:
    db 3,5,199,62,151,60,100
    db 3,6,135,60,0,151,67,100
    db 3,9,135,67,0,151,72,110,151,76,100
    db 3,8,135,72,0,135,76,0,199,55
    db 0,0
fx_over:
    db 4,3,151,72,100
    db 4,6,135,72,0,151,67,95
    db 4,6,135,67,0,151,63,90
    db 6,6,135,63,0,151,48,95
    db 4,3,135,48,0
    db 0,0
ufo_on: db 230,0,64,150,69,72
ufo_off: db 134,69,0,230,0,64
ufo_bend_low: db 230,0,32
ufo_bend_high: db 230,0,96
; Auto-generated by embed_intro.py. Do not edit these records by hand.
; Each record: absolute timer tick, byte count (<=64), MIDI payload.
; Count zero = end marker.
; BEGIN GENERATED INTRO TABLES
intro25:
    db 0,40,192,38,193,62,194,81,195,90,196,99,197,101,198,103,199,55,144,36,86,146,60,48,147,48,58,147,55,45,148,48,76,151,36,96,153,36,70,153,49,84
    db 3,3,149,43,67
    db 4,3,137,36,0
    db 5,3,130,60,0
    db 6,12,135,36,0,137,49,0,230,0,64,150,76,76
    db 9,6,128,36,0,230,0,32
    db 13,12,230,0,16,144,36,67,146,60,48,153,42,48
    db 16,6,137,42,0,230,0,64
    db 17,3,130,60,0
    db 19,3,230,0,112
    db 22,6,128,36,0,230,0,32
    db 25,18,134,76,0,230,0,64,144,39,67,146,63,48,153,36,70,153,57,63
    db 27,3,133,43,0
    db 29,3,137,36,0
    db 30,6,130,63,0,137,57,0
    db 34,3,128,39,0
    db 38,9,144,35,67,146,59,48,153,42,48
    db 41,3,137,42,0
    db 42,3,130,59,0
    db 47,12,128,35,0,131,48,0,131,55,0,132,48,0
    db 50,24,144,36,86,145,60,91,146,60,48,147,51,58,147,58,45,148,51,62,153,36,70,153,38,79
    db 53,3,137,38,0
    db 54,3,137,36,0
    db 55,3,130,60,0
    db 59,3,128,36,0
    db 60,3,129,60,0
    db 63,18,230,0,64,144,43,67,145,63,91,146,67,48,150,81,76,153,42,48
    db 66,6,137,42,0,230,0,32
    db 67,3,130,67,0
    db 69,3,230,0,16
    db 72,6,128,43,0,230,0,64
    db 73,3,129,63,0
    db 75,18,230,0,112,144,39,67,145,67,91,146,63,48,153,36,70,153,46,58
    db 78,3,230,0,32
    db 79,3,137,36,0
    db 80,6,130,63,0,137,46,0
    db 81,6,134,81,0,230,0,64
    db 84,3,128,39,0
    db 85,3,129,67,0
    db 88,15,144,35,67,145,70,91,146,59,48,149,46,62,153,42,48
    db 91,3,137,42,0
    db 92,3,130,59,0
    db 97,12,128,35,0,131,51,0,131,58,0,132,51,0
    db 98,3,129,70,0
    db 100,33,144,36,86,145,60,96,145,63,96,145,67,96,146,60,48,147,48,58,147,55,45,148,48,68,151,48,91,153,36,70,153,49,86
    db 104,3,137,36,0
    db 105,3,130,60,0
    db 106,9,133,46,0,135,48,0,137,49,0
    db 109,3,128,36,0
    db 112,9,129,60,0,129,63,0,129,67,0
    db 113,9,144,36,67,146,60,48,153,42,48
    db 116,3,137,42,0
    db 117,3,130,60,0
    db 119,6,230,0,64,150,79,76
    db 122,6,128,36,0,230,0,32
    db 125,24,230,0,16,144,41,67,145,62,96,145,65,96,145,70,96,146,65,48,153,36,70,153,38,81
    db 128,6,137,38,0,230,0,64
    db 129,3,137,36,0
    db 130,3,130,65,0
    db 131,3,230,0,112
    db 134,6,128,41,0,230,0,32
    db 137,9,129,62,0,129,65,0,129,70,0
    db 138,15,134,79,0,230,0,64,144,43,67,146,67,48,153,42,48
    db 141,3,137,42,0
    db 142,3,130,67,0
    db 147,12,128,43,0,131,48,0,131,55,0,132,48,0
    db 150,24,144,38,86,145,70,91,146,62,48,147,46,58,147,53,45,148,55,70,153,36,70,153,57,76
    db 154,3,137,36,0
    db 155,3,130,62,0
    db 156,3,137,57,0
    db 159,3,128,38,0
    db 160,3,129,70,0
    db 163,15,144,35,67,145,67,91,146,59,48,149,48,68,153,42,48
    db 166,3,137,42,0
    db 167,3,130,59,0
    db 172,9,128,35,0,230,0,64,150,84,76
    db 173,3,129,67,0
    db 175,18,230,0,32,144,36,67,145,63,91,146,60,48,153,36,70,153,38,88
    db 178,6,137,38,0,230,0,16
    db 179,3,137,36,0
    db 180,3,130,60,0
    db 181,6,230,0,64,153,38,85
    db 184,9,128,36,0,137,38,0,230,0,112
    db 185,3,129,63,0
    db 188,33,230,0,32,144,36,67,145,60,96,145,63,96,145,67,96,145,72,96,146,60,48,151,60,113,153,36,110,153,42,48,153,49,112
    db 189,3,132,55,0
    db 191,12,133,48,0,134,84,0,137,42,0,230,0,64
    db 192,3,130,60,0
    db 194,3,137,36,0
    db 197,15,128,36,0,131,46,0,131,53,0,135,60,0,137,49,0
    db 199,12,129,60,0,129,63,0,129,67,0,129,72,0
    db 200,0
intro30:
    db 0,40,192,38,193,62,194,81,195,90,196,99,197,101,198,103,199,55,144,36,86,146,60,48,147,48,58,147,55,45,148,48,76,151,36,96,153,36,70,153,49,84
    db 4,3,149,43,67
    db 5,3,137,36,0
    db 6,3,130,60,0
    db 8,12,135,36,0,137,49,0,230,0,64,150,76,76
    db 11,6,128,36,0,230,0,32
    db 15,12,230,0,16,144,36,67,146,60,48,153,42,48
    db 19,6,137,42,0,230,0,64
    db 21,3,130,60,0
    db 23,3,230,0,112
    db 26,6,128,36,0,230,0,32
    db 30,18,134,76,0,230,0,64,144,39,67,146,63,48,153,36,70,153,57,63
    db 32,3,133,43,0
    db 35,3,137,36,0
    db 36,6,130,63,0,137,57,0
    db 41,3,128,39,0
    db 45,9,144,35,67,146,59,48,153,42,48
    db 49,3,137,42,0
    db 51,3,130,59,0
    db 56,12,128,35,0,131,48,0,131,55,0,132,48,0
    db 60,24,144,36,86,145,60,91,146,60,48,147,51,58,147,58,45,148,51,62,153,36,70,153,38,79
    db 64,3,137,38,0
    db 65,3,137,36,0
    db 66,3,130,60,0
    db 71,3,128,36,0
    db 73,3,129,60,0
    db 75,18,230,0,64,144,43,67,145,63,91,146,67,48,150,81,76,153,42,48
    db 79,6,137,42,0,230,0,32
    db 81,3,130,67,0
    db 83,3,230,0,16
    db 86,6,128,43,0,230,0,64
    db 88,3,129,63,0
    db 90,18,230,0,112,144,39,67,145,67,91,146,63,48,153,36,70,153,46,58
    db 94,3,230,0,32
    db 95,3,137,36,0
    db 96,6,130,63,0,137,46,0
    db 98,6,134,81,0,230,0,64
    db 101,3,128,39,0
    db 103,3,129,67,0
    db 105,15,144,35,67,145,70,91,146,59,48,149,46,62,153,42,48
    db 109,3,137,42,0
    db 111,3,130,59,0
    db 116,12,128,35,0,131,51,0,131,58,0,132,51,0
    db 118,3,129,70,0
    db 120,33,144,36,86,145,60,96,145,63,96,145,67,96,146,60,48,147,48,58,147,55,45,148,48,68,151,48,91,153,36,70,153,49,86
    db 125,3,137,36,0
    db 126,3,130,60,0
    db 128,9,133,46,0,135,48,0,137,49,0
    db 131,3,128,36,0
    db 134,9,129,60,0,129,63,0,129,67,0
    db 135,9,144,36,67,146,60,48,153,42,48
    db 139,3,137,42,0
    db 141,3,130,60,0
    db 143,6,230,0,64,150,79,76
    db 146,6,128,36,0,230,0,32
    db 150,24,230,0,16,144,41,67,145,62,96,145,65,96,145,70,96,146,65,48,153,36,70,153,38,81
    db 154,6,137,38,0,230,0,64
    db 155,3,137,36,0
    db 156,3,130,65,0
    db 158,3,230,0,112
    db 161,6,128,41,0,230,0,32
    db 164,9,129,62,0,129,65,0,129,70,0
    db 165,15,134,79,0,230,0,64,144,43,67,146,67,48,153,42,48
    db 169,3,137,42,0
    db 171,3,130,67,0
    db 176,12,128,43,0,131,48,0,131,55,0,132,48,0
    db 180,24,144,38,86,145,70,91,146,62,48,147,46,58,147,53,45,148,55,70,153,36,70,153,57,76
    db 185,3,137,36,0
    db 186,3,130,62,0
    db 188,3,137,57,0
    db 191,3,128,38,0
    db 193,3,129,70,0
    db 195,15,144,35,67,145,67,91,146,59,48,149,48,68,153,42,48
    db 199,3,137,42,0
    db 201,3,130,59,0
    db 206,9,128,35,0,230,0,64,150,84,76
    db 208,3,129,67,0
    db 210,18,230,0,32,144,36,67,145,63,91,146,60,48,153,36,70,153,38,88
    db 214,6,137,38,0,230,0,16
    db 215,3,137,36,0
    db 216,3,130,60,0
    db 218,6,230,0,64,153,38,85
    db 221,9,128,36,0,137,38,0,230,0,112
    db 223,3,129,63,0
    db 225,33,230,0,32,144,36,67,145,60,96,145,63,96,145,67,96,145,72,96,146,60,48,151,60,113,153,36,110,153,42,48,153,49,112
    db 227,3,132,55,0
    db 229,12,133,48,0,134,84,0,137,42,0,230,0,64
    db 231,3,130,60,0
    db 233,3,137,36,0
    db 236,15,128,36,0,131,46,0,131,53,0,135,60,0,137,49,0
    db 239,12,129,60,0,129,63,0,129,67,0,129,72,0
    db 240,0
; END GENERATED INTRO TABLES

; ==========================================================================
; 14 / MUTABLE STATE AND WORKSPACE
; ==========================================================================
; All scalar state is in RAM, initialised as needed. Word values use
; Z80 little-endian storage. See individual declarations below.
introactive: db 0              ; Title sequencer active in menu.
introptr: dw 0                  ; Current intro table or cleanup pitch-list pointer (word).
introstart: db 0                ; Timer low byte at intro start.
introlimit: db 0                ; 200/240 tick deadline.
menutick: db 0                 ; Menu idle timer origin.
demo: db 0                     ; 1 = automatic attract game.
demogate: db 0                 ; Ignore launch key until release.
demo_rows: db 0                ; Remaining rows during AI scan.
demo_target: db 0              ; Chosen target / cannon left edge.
demoticks: dw 0                ; Remaining observed game updates.
savedsp: dw 0                   ; Original LDOS stack pointer.
midi: db 0                      ; 0=audio unavailable, 1=MIDI enabled.
musicrate: db 6                 ; Ticks per gameplay note pair (5/6).
musicwait: db 0                 ; LDOS ticks to next pair.
musicclock: db 0                ; Last consumed LDOS tick (modulo 256).
musiclive: db 0                 ; Set after first render, retained across waves.
musicindex: db 0                ; Index 0..15 into both melody tables.
oldbass: db 0                   ; Last queued bass pitch.
oldupper: db 0                  ; Last queued upper pitch.
qcount: db 0                    ; Remaining bytes in pending queue, 0=empty.
qpos: db 0                      ; Offset of next byte to transmit.
lasttick: db 0                  ; Previous observed timer low byte.
lives: db 3                     ; Remaining player lives.
wave: db 1                      ; Wave counter (byte, HUD shows low nibble).
score: db 48,48,48,48           ; Four ASCII decimal digits.
hiscore: db 48,48,48,48         ; Session high score; retained across menu.
px: db 0                        ; Leftmost player column (1..61).
shotx: db 0                     ; Laser column.
shoty: db 0                     ; Laser row, zero=inactive.
fireheld: db 0                  ; SPACE edge-detection latch.
ax: db 0                        ; Left edge of formation base (1..19).
ay: db 0                        ; Top row of formation.
direction: db 0                 ; 0=left, 1=right.
alienwait: db 0                 ; Countdown to next formation movement.
alive: db 0                     ; Remaining live alien count.
bombx: db 0                     ; Enemy bomb column.
bomby: db 0                     ; Enemy bomb row, zero=inactive.
bombwait: db 0                  ; Countdown before next launch.
bombphase: db 0                 ; Subcounter for three-tick bomb movement.
launchx: db 0                   ; Candidate firing column from last render.
launchy: db 0                   ; Candidate firing row, zero=no candidate.
cooldown: db 0                  ; Player invulnerability/blink countdown.
effect: db 0                    ; 0 none, 1 laser, 2 alien, 3 player, 4 UFO.
rowindex: db 0                  ; Current formation row index.
rowy: db 0                      ; Current top character row.
colx: db 0                      ; Current alien left column.
colleft: db 0                   ; Remaining aliens to scan in current row.
phase: db 0                     ; Pixel Y offset within a character row.
anim: db 0                      ; Alternate alien artwork every step.
ufox: db 0                      ; Mystery saucer column, 0=inactive.
ufowait: db 100                 ; Countdown to saucer appearance.
row_dest: dw 0                  ; Cached destination, advances seven cells per alien.
row_shot: db 0                  ; Current row can intersect active laser.
row_sprite: dw 0                ; Cached packed sprite pointer for current row.
flagptr: dw 0                   ; Pointer to current presence flag.
fxptr: dw 0
fxactive: db 0
fxwait: db 0
ufoaudio: db 0
ufophase: db 0
ending: db 0
queue: ds 64                    ; 64-byte linear UART batch.
aliens: ds 35                   ; 5 rows x 7 live flags.
shield: ds 128                  ; Two rows, each 64 cells.
screen: ds 1024                 ; 64*16 off-screen character buffer.
stack: ds 128                   ; 128-byte private descending stack storage.
stacktop:                       ; Initial SP points just above stack allocation.

; CLEAR can start or skip the title at the menu. Require its release
; before gameplay interprets it as the return-to-menu command.
begin_release:
    ld a,(0x3840)
    bit 2,a
    jp nz,quit
    bit 1,a
    jp nz,begin_release
    jp begin
