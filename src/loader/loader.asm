architecture chip32.vm

// Genesis for Analogue Pocket: the loader.
//
// The Pocket runs this small program (core.json's chip32_vm) in place of its own loading,
// at a start, a wake from Sleep and a game picked from Core Settings. It reads the
// cartridge's serial, starts the bitstream that game needs, and loads the slots as the
// Pocket would have:
//
//   0  bitstream.rbf_r   every game but one
//   1  svp.rbf_r         Virtua Racing, with the SVP, the chip in its cartridge
//
// LOADF asks the core for the slot, with the file's size, and HOST 0x4002 tells it the
// slots are all in, just as the Pocket's own loading does, so the core can't tell the two
// apart. Two things are done here that a loader may leave undone:
//
//   - The table of the slots' sizes, which the core takes the ROM's size from. Other cores'
//     loaders have found it empty, so it is filled in here, before the ROM goes in.
//   - The core put into reset, as it is after a new bitstream, in case the Pocket keeps the
//     one it has when the next game needs the same: a console left running would look for
//     its save before the save is in.
//
// A save that is on the card but can't be read stops the start with a message. Without it
// the game would begin with no save and the Pocket would write that over the good one.
//
// Assembled by tools/loader.sh into dist/Cores/frazilpop.Genesis/loader.bin; run against a
// Pocket of its own by tools/loader-test.sh.

constant core_main = 0
constant core_svp = 1

// data.json's slots
constant slot_game = 0
constant slot_save = 10
constant slot_analogizer = 330

constant serial_at = 0x183              // in the ROM's header, eight characters
constant buffer = 0x1b00

constant host_command = 0xf8000000      // the core's side of the bridge (core_bridge_cmd.v)
constant reset_enter = 0x434d0010
constant table_game_id = 0xf8002000     // the slots' table: an id and a size each, in data.json's order
constant table_game_size = 0xf8002004
constant table_save_id = 0xf8002008     // (the save's size the core writes itself, all the time)
constant table_analogizer_id = 0xf8002010
constant table_analogizer_size = 0xf8002014

constant host_continue = 0x4002

// 0x0000, where an error in this program goes, and 0x0002, where it starts
                jp crashed
                jp start

start:
                ld r1,#slot_game
                open r1,r10                 // r10 the ROM's size
                jp nz,no_game

                // the serial; a file too short to have one is any other game
                ld r9,#core_main
                ld r1,#serial_at
                seek r1
                jp nz,chosen
                ld r1,#buffer
                ld r2,#8
                read r1,r2
                jp nz,chosen
                ld r2,#buffer
                ld r1,#serial_world
                test r1,r2
                jp z,virtua_racing
                ld r1,#serial_japan
                test r1,r2
                jp nz,chosen
virtua_racing:
                ld r9,#core_svp
chosen:
                close
                core r9

                ld r1,#host_command
                ld r2,#reset_enter
                pmpw r1,r2

                ld r1,#table_game_id
                ld r2,#slot_game
                pmpw r1,r2
                ld r1,#table_game_size
                pmpw r1,r10
                ld r1,#table_save_id
                ld r2,#slot_save
                pmpw r1,r2

                ld r1,#slot_game
                loadf r1
                jp nz,no_game

                // the save, when there is one
                ld r1,#slot_save
                queryslot r1
                jp nz,no_save
                loadf r1
                jp nz,bad_save
no_save:
                // analogizer.bin, when there is one; without it the core has the adapter off
                ld r1,#slot_analogizer
                queryslot r1
                jp nz,no_analogizer
                open r1,r3
                jp nz,no_analogizer
                close
                ld r1,#table_analogizer_id
                ld r2,#slot_analogizer
                pmpw r1,r2
                ld r1,#table_analogizer_size
                pmpw r1,r3
                ld r1,#slot_analogizer
                loadf r1
no_analogizer:
                ld r1,#host_continue
                host r1,r1
                exit 0

no_game:
                ld r1,#message_game
                printf r1
                exit 1
bad_save:
                ld r1,#message_save
                printf r1
                exit 1
crashed:
                ld r1,#message_crash
                printf r1
                err r2,r3
                hex.b r2
                ld r1,#message_at
                printf r1
                hex.w r3
                ld r1,#message_end
                printf r1
                exit 1

serial_world:
                db "MK-1229 ",0             // the United States' and Europe's
serial_japan:
                db "G-7001  ",0

// Every message a player can see, 40 characters at most, a line feed to show it.
//   message_game    the game's file can't be opened or read
//   message_save    the save is on the card and can't be read
//   message_crash   this program went wrong: "Loader error 0x03 at 0x0042"
message_game:
                db "The game couldn't be read.",10,0
message_save:
                db "The save couldn't be read. Try again.",10,0
message_crash:
                db "Loader error 0x",0
message_at:
                db " at 0x",0
message_end:
                db 10,0
