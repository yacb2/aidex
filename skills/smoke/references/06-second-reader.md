# The second reader

Row G1, at module and full. Whoever read the code and wrote the table also decides, without noticing,
what the table forgets. A fresh agent that knows neither the area nor any result asks one thing: which
line of this code could be wrong without any row going red.

## How to send it

After `walk-table.py start` says `ready` and before the first click; the ground can be prepared
meanwhile. One `aidex:lookup-sonnet` per area, all at once, with this brief:

- files to read first: this file (the section below is its method), then the table;
- the area in one line, with its code folders on the server and on the screen side;
- the output, `second-reader.tsv` beside the table; to return: files opened, counts, the suspects, and
  what it deliberately left alone.

Never tell it what you suspect or found, nor that something was missed: that makes it look there.

Then every `suspect` becomes a row, and so does every `gap` whose failure costs a person data, money,
access or a wrong figure, each under the check code it belongs to. The rest are rows too when a script
can do them, or one line under "not tested". What it says is a claim: the walk decides whether it is a
fault. Fill G1 with the path and the counts: lines named, rows added, left out.

## The method

1. Read the table. A row covers exactly what its `expect` says, for the element, the role and the case
   it names, and nothing wider: "figures match" over one column does not cover the column beside it.
2. List the code of the area from the server's side and from the screen's: views, serializers, services,
   queries, and the components, hooks and helpers the screens use. Open every file; do not sample.
3. Go through it condition by condition. A condition is any line that decides something: a filter, a
   guard that refuses, a permission, a comparison, a set or date computed, a field sent or left out, a
   value formatted, a cache or a remembered choice, a default. For each, imagine it gone, turned round
   or one step off, and name the row that would fail. No row, or a row that would still pass: a gap.
4. Look at the condition itself while you are there. When it already looks wrong (its message or its
   sibling says another thing, a case is missing), mark it `suspect`, also when a row names it.

Read only; start nothing. One line per finding, suspects first, then the ones whose failure costs a
person most (data lost or seen by who may not, a wrong figure, something in use deleted), 40 at most:

`suspect|gap <TAB> file:line <TAB> what the condition decides <TAB> element and role <TAB> what to do <TAB> what must hold`

The last two are written so that somebody who has not read the code can do them in the running app or
by direct request.
