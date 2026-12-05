program CountCheck;
var
    n, i, total: integer;
begin
    readln(n);
    i := 0;
    total := 0;

    while i < n do
    begin
        i := i + 1;
        if i > 3 then
            total := total + (i - 1)
        else
            total := total + i;
    end;

    writeln(total);
end.
