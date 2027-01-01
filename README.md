# helix

**Saves data on several machines at once, so that losing one of them loses nothing.** Like the two strands of DNA, each copy is enough to make another. It is a small database of names and values, with Raft to agree and SQLite to
store, and runs inside your program.

## What it is for

If something is saved on one machine only, it is gone when that machine is. With helix three machines (or five) keep a copy each. When you hear that something is saved, it is on most of their disks already.

- **Nothing to run beside it.** No database server: it is a library, and its machines are the ones that your program runs on.
- **It looks after itself.** Machines find each other, a lost one is replaced by a spare, one with an empty disk gets everything anew, and one whose disk has gone bad is noticed.
- **It never guesses.** If most machines are out of reach it stops saving, rather than let two halves go different ways.

Use it for what must be right and is not huge: orders, settings, who owns what, where a long piece of work has got to. Every machine has all of it, and every save takes a trip to the others, so it is not for videos or for
millions of saves a second. What may be lost stays in the memory of an [actor](https://github.com/Maplesoup/blood-cells).

It needs a Blood with a few additions: see [getting started](#getting-started). A prototype, for Linux on x86-64.

## Getting started

It needs a Blood with a few additions, which is in [Maplesoup/blood](https://github.com/Maplesoup/blood/tree/actors-proto), on the branch `actors-proto`. To build that takes about ten minutes, and 16 GB of memory with some swap, on Linux with
Clang 23: the steps are in [the workflow that does it](https://github.com/Maplesoup/blood/blob/actors-proto/.github/workflows/proto-compiler.yml). Put the `blood` that comes out of it in your path.

```sh
git clone https://github.com/Maplesoup/blood-helix && cd blood-helix
sh setup.sh                    # fetches what it is built with into this folder
blood test pkg/helix
```

These try it for real, as whole programs:

```sh
sh apps/helix/check.sh
```

Your own program goes into a folder under `apps`. It is listed in `workspace.blood`, and has `Dep { name: "helix", .. }` in its `package.blood`.

## Saving something

Each machine has one actor that keeps the records, and any of them will do.

    @derive(cells.Kinds) pub enum All { Shop(Shop.Msg), Records(helix.Records.Msg) }

    pub fn run(seat: graft.Seat) needs { cells.Host } {
        cells.system<All>(seat, 100_000u64, cells.Limits {}) { p => helix.beside(p, helix.Spec { file: "records.db" }) }
    }

    // In an actor, which asks the one of its own machine:
    ctx.ask(helix.records(ctx.me.machine()), helix.Records.msg_put("orders/17", bytes), std.time.seconds(20), Shop.then_saved())
    fn saved(mut s: Counter, reply: cells.Reply<bool>) { if reply is .Got(_) { .. } }

| | answers |
|---|---|
| `msg_put(name, value)` | `true`: this is the value now |
| `msg_once(name, value)` | `true` if there was none, or this one. `false`: somebody else was first, with something else |
| `msg_drop(name)` | `true` |
| `msg_get(name)` | an `Option<Vec<u8>>`, as it is now, whoever wrote it |
| `msg_list(beginning, after, most, values)` | the next `most` that begin like this and come after `after`, in the order of their names. Without `values` only the names |
| `msg_write([..])` | several `Op`s at once: all or nothing. What came of each |
| `msg_state()` | who leads, who is silent, and what is wrong |

**When it is answered, it is saved.** `TooLate` and `Down` mean that nobody can tell: it may have been done, or be done a little later. So ask again, which does no harm for all but `write`. What
must happen once gets a name of its own and `msg_once`: then it may be asked for any number of times. The one that is asked tries for half a minute by itself, so give it 20 seconds or so.

A job, or anything else that is not an actor, uses the service `helix.Quorum`: see `line.blood`. For tests there is `Quorum.Pretend`.

There is no limit for a value but that of a message, 16 MB, and it goes to all copies: keep to some megabytes, and put files elsewhere.

## The machines

`helix.beside(p, spec)` runs beside the actors of a program on every machine that is to have a copy, and `spec` says how. The records are number 1 of their kind, so a program has one such group. A program that
does nothing else is in `apps/helix`, with a command to look at the records: `helix state`, `helix get NAME` and so on, in the folder of any machine.

- **To begin**, start as many as there are to be copies (`copies`, 3 if not said, the same on all). A machine that has nothing first looks for a group, and joins it. If it finds none for three
  seconds (`look`), and as many as there are to be are there and have nothing either, they found one. One that is alone, or has lost its disk, never does. With `copies: 1` a single machine keeps them, and they are gone with it.
- **More than that are spares.** They have a copy, too, and do not vote. If one that votes is silent for five minutes (`gone`), or comes back with an empty disk on the same
  machine, a spare takes its place. So replace a machine by starting another one: there is nothing to tell anybody.
- **With three, one may be lost, and with five, two.** If most are gone nothing can be saved or read until they are back. That is on purpose: two halves that both go on could not be put together
  again.
- `place`: what a machine goes down with, such as the computer that a pod is on, or a building. Copies are kept in as many places as there are, and `helix state` warns if losing one would
  be too much.
- `backup`: a folder in which whoever leads puts all there is once an hour, a day of them. For the day on which too many disks are lost:
  `helix restore BACKUP FILE MACHINE` makes a new group of it on one machine.
- **If two groups were founded apart** and then meet, one of them may have nothing: it is over by itself, and its machines join the other. If both have records, the newer one saves nothing more and
  `helix state` says so. Nothing is thrown away, as only a person can tell which one counts. To choose, stop the machines of the other one, move their `records.db*` away, and start them again: they
  join. A backup counts as being as old as the group that it is from.
- What machines tell each other goes by way of their nodes of actors, and is neither sealed nor encrypted: use a private network.

## Which part does what

| | |
|---|---|
| `records.blood` | the actor: what others ask, and who finds whom |
| `node.blood`, `govern.blood` | Raft: who leads, what is agreed on, who is a member, and which group goes on. Knows of no disk, clock or network |
| `disk.blood` | what Raft needs of a disk. `sqlite.blood` is the real one, `memory.blood` the one for tests |
| `member.blood` | brings these together on a machine |

It needs nothing of [marrow](https://github.com/Maplesoup/blood-marrow), nor marrow of it: marrow knows who is there at this moment, and Raft who belongs to it, there or not.

## What happens if

| | |
|---|---|
| the one that leads dies | the others choose another one after one or two seconds. Who asked waits, and is then answered |
| it is cut off, and does not know | it can not save or answer anything without most of the others |
| a machine was away | it gets what it has missed |
| a disk gives back something else than was written | found when it is read, and by comparing: each part of the records is looked at every ten minutes or so on all machines. That machine puts its file aside and gets all anew |
| a disk is full | that machine waits and tries again, the others go on |
| the program gets a new release | the actor goes over to it, and the new one opens the file once the old one has closed it, about half a second later. Meanwhile the others go on |

## How it is made

[Raft](https://raft.github.io/raft.pdf): one leads, all have the same list, and what most have on their disks counts. `node.blood` has the rules, `govern.blood` who is a member and whether all have
the same. Both are only told what came and what time it is. `records.blood` is the actor: it takes what comes, passes on what others lead, and hands all that has come together to one job, `Keep.step` in
`member.blood`, which does what the rules say with the file. So what comes at the same time goes to the disk together. `Disk` is what a member keeps, and may be something else than `Disk.Sqlite`. That is
one SQLite file (written by [bsqlite](https://github.com/anomalyco/blood/tree/v0.0.30/pkg/bsqlite), read by any), which waits for the disk each time.

- `helix sim 1 200` runs 200 pretended groups in which machines crash, lose disks and are cut apart. `helix sim 1 10 rot`: disks that rot, too.
- `sh apps/helix/check.sh`: five real ones and one that writes. A new release takes over meanwhile, the one that leads is killed over and over, disks are lost, one rots, all are lost and come back from a backup.

On one computer with four cores and six machines on it: 3.3 ms for a save, 0.6 ms for a read, 2,200 saves a second from 32 at once.

## What it does not do

- One group keeps everything, so all of it has to fit on each machine, and one leads for all.
- IPv4 only.
- A machine that lies is believed. It guards against crashes and bad disks, not against whoever gets into its network.
- If a step at the file crashes because of a fault in this library, that machine keeps nothing more until its program is started again. The others go on.
