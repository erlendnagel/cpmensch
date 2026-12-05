program RecSum;
var
    x, ans: integer;

function SumTo(n: integer): integer;
var
    acc: integer;
begin
    if n = 0 then
        SumTo := 0
    else
    begin
        acc := SumTo(n - 1);
        SumTo := acc + n;
    end;
end;

begin
    readln(x);
    ans := SumTo(x);
    writeln(ans);
end.
