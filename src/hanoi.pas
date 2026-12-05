program Hanoi;
var
  disks, totalMoves: integer;

function Pow2(n: integer): integer;
begin
  if n <= 0 then
    Pow2 := 1
  else
    Pow2 := 2 * Pow2(n - 1);
end;

procedure MoveDisk(n, fromPeg, toPeg, auxPeg: integer);
begin
  if n = 1 then
    begin
      writeln(fromPeg);
      writeln(toPeg);
      totalMoves := totalMoves + 1;
    end
  else
    begin
      MoveDisk(n - 1, fromPeg, auxPeg, toPeg);
      writeln(fromPeg);
      writeln(toPeg);
      totalMoves := totalMoves + 1;
      MoveDisk(n - 1, auxPeg, toPeg, fromPeg);
    end;
end;

begin
  readln(disks);
  if (disks >= 1) and (disks <= 10) then
    begin
      totalMoves := 0;
      MoveDisk(disks, 1, 3, 2);
      writeln(totalMoves);
      writeln(Pow2(disks) - 1);
    end
  else
    writeln(-1);
end.