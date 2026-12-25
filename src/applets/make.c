#include <errno.h>
#include <fcntl.h>
#include <syscalls.h>

#define MAX_RULES 16
#define MAX_PREREQS 32
#define MAX_RECIPES 24
#define MAX_VARS 8
#define NAME_CAP 64
#define VAR_NAME_CAP 16
#define VALUE_CAP 128
#define RECIPE_CAP 128
#define LINE_CAP 256
#define MAX_DEPTH 16
#define SHELL_LINE_CAP 60

char rule_names[1024];
int rule_prereq_count[MAX_RULES];
int rule_recipe_count[MAX_RULES];
int rule_state[MAX_RULES];
char prereq_names[2048];
char recipe_text[3072];
char var_names[128];
char var_values[1024];
char linebuf[LINE_CAP];
char parsebuf[LINE_CAP];
unsigned int statbuf[6];
unsigned int mtime[2];
char *recipe_argv[3];
int rule_count;
int prereq_count;
int recipe_count;
int var_count;
int current_rule;
int walk_rule[16];
int walk_prereq[16];
int walk_stale[16];
int walk_top;
int dry_run;
unsigned int rule_stamp_lo[16];
unsigned int rule_stamp_hi[16];

int put_fd(int fd, char *s) {
    int n;
    n = 0;
    while (s[n] != 0) n = n + 1;
    return _swrite(fd, s, n);
}

void put_num(int fd, int v) {
    char digits[6];
    int i;
    if (v < 0) {
        _swrite(fd, "-", 1);
        v = 0 - v;
    }
    if (v == 0) {
        _swrite(fd, "0", 1);
        return;
    }
    i = 0;
    while (v > 0) {
        digits[i] = 48 + v % 10;
        v = v / 10;
        i = i + 1;
    }
    while (i > 0) {
        i = i - 1;
        _swrite(fd, digits + i, 1);
    }
}

int diag(char *s) {
    put_fd(2, s);
    put_fd(2, "\n");
    return 0;
}

int fail(int code, char *s) {
    diag(s);
    return code;
}

int recipe_fail(char *target, int status) {
    put_fd(2, "make: ");
    put_fd(2, target);
    put_fd(2, ": recipe exit ");
    put_num(2, status);
    put_fd(2, "\n");
    return 1;
}

int str_eq(char *a, char *b) {
    int i;
    i = 0;
    while (a[i] != 0 && a[i] == b[i]) i = i + 1;
    return a[i] == b[i];
}

int copy_str(char *dst, char *src, int cap) {
    int i;
    i = 0;
    while (src[i] != 0) {
        if (i >= cap - 1) return -1;
        dst[i] = src[i];
        i = i + 1;
    }
    dst[i] = 0;
    return 0;
}

int find_var(char *name, int len) {
    int i;
    int j;
    i = 0;
    while (i < var_count) {
        j = 0;
        while (j < len && var_names[i * VAR_NAME_CAP + j] == name[j]) j = j + 1;
        if (j == len && var_names[i * VAR_NAME_CAP + j] == 0) return i;
        i = i + 1;
    }
    return -1;
}

int emit_var(char *name, int len, char *dst, int cap, int out) {
    int idx;
    int j;
    idx = find_var(name, len);
    if (idx < 0) return -1;
    j = 0;
    while (var_values[idx * VALUE_CAP + j] != 0) {
        if (out >= cap - 1) return -2;
        dst[out] = var_values[idx * VALUE_CAP + j];
        out = out + 1;
        j = j + 1;
    }
    return out;
}

int expand_line(char *src, char *dst, int cap) {
    int i;
    int o;
    int start;
    i = 0;
    o = 0;
    while (src[i] != 0) {
        if (src[i] == '$') {
            if (src[i + 1] != '(') return -1;
            i = i + 2;
            start = i;
            while (src[i] != 0 && src[i] != ')') i = i + 1;
            if (src[i] != ')' || i == start || i - start >= VAR_NAME_CAP) return -1;
            o = emit_var(src + start, i - start, dst, cap, o);
            if (o < 0) return o;
            i = i + 1;
        } else {
            if (o >= cap - 1) return -2;
            dst[o] = src[i];
            o = o + 1;
            i = i + 1;
        }
    }
    dst[o] = 0;
    return o;
}

int find_rule(char *name) {
    int i;
    i = 0;
    while (i < rule_count) {
        if (str_eq(rule_names + i * NAME_CAP, name)) return i;
        i = i + 1;
    }
    return -1;
}

int get_mtime(char *name) {
    int fd;
    int r;
    fd = _sopenf(name, O_READ);
    if (fd < 0) {
        if (_serrno() == ENOENT) return -1;
        return -2;
    }
    r = _sstat(fd, statbuf);
    if (r < 0) {
        _sclose(fd);
        return -2;
    }
    mtime[0] = statbuf[4];
    mtime[1] = statbuf[5];
    if (_sclose(fd) < 0) return -2;
    return 0;
}

int run_recipe(char *text, char *target) {
    int pid;
    if (dry_run) {
        put_fd(1, text);
        put_fd(1, "\n");
        return 0;
    }
    recipe_argv[0] = "sh";
    recipe_argv[1] = "-c";
    recipe_argv[2] = text;
    pid = _sspawnv("sh", recipe_argv, 3);
    if (pid < 0) return fail(3, "make: recipe spawn I/O error");
    if (_swait(pid, mtime) != pid) return fail(3, "make: recipe wait I/O error");
    if (mtime[0] != 0) return recipe_fail(target, mtime[0]);
    return 0;
}

int read_line(int fd) {
    int n;
    int r;
    char ch;
    n = 0;
    while (1) {
        ch = 0;
        r = _sread(fd, &ch, 1);
        if (r < 0) return -2;
        if (r == 0) {
            if (n == 0) return -1;
            break;
        }
        if (ch == 10) break;
        if (ch != 13) {
            if (n >= LINE_CAP - 1) return -3;
            linebuf[n] = ch;
            n = n + 1;
        }
    }
    linebuf[n] = 0;
    return n;
}

int name_char(char c) {
    if (c >= 'A' && c <= 'Z') return 1;
    if (c >= 'a' && c <= 'z') return 1;
    if (c >= '0' && c <= '9') return 1;
    if (c == '_') return 1;
    return 0;
}

int valid_name(char *name) {
    int i;
    i = 0;
    while (name[i] != 0) {
        if (!name_char(name[i])) return -1;
        i = i + 1;
    }
    return i;
}

int store_var(char *name, char *value) {
    int i;
    int idx;
    idx = -1;
    i = 0;
    while (i < var_count) {
        if (str_eq(var_names + i * VAR_NAME_CAP, name)) idx = i;
        i = i + 1;
    }
    if (idx < 0) {
        if (var_count >= MAX_VARS) return fail(2, "make: variable table full");
        idx = var_count;
        var_count = var_count + 1;
    }
    if (copy_str(var_names + idx * VAR_NAME_CAP, name, VAR_NAME_CAP) < 0) return fail(2, "make: variable name too long");
    if (copy_str(var_values + idx * VALUE_CAP, value, VALUE_CAP) < 0) return fail(2, "make: variable value too long");
    return 0;
}

int add_variable(char *line, int eq) {
    char *name;
    char *value;
    int i;
    line[eq] = 0;
    i = eq;
    while (i > 0 && (line[i - 1] == ' ' || line[i - 1] == 9)) i = i - 1;
    line[i] = 0;
    name = line;
    while (*name == ' ' || *name == 9) name = name + 1;
    value = line + eq + 1;
    while (*value == ' ' || *value == 9) value = value + 1;
    i = 0;
    while (value[i] != 0) i = i + 1;
    while (i > 0 && (value[i - 1] == ' ' || value[i - 1] == 9)) i = i - 1;
    value[i] = 0;
    i = valid_name(name);
    if (i <= 0) return fail(1, "make: syntax error");
    return store_var(name, value);
}

int add_prereqs(int idx, char *line, int pos) {
    char *p;
    int i;
    int j;
    i = pos;
    while (line[i] != 0) {
        while (line[i] == ' ' || line[i] == 9) i = i + 1;
        if (line[i] == 0) break;
        p = line + i;
        while (line[i] != 0 && line[i] != ' ' && line[i] != 9) i = i + 1;
        j = line[i];
        if (j != 0) {
            line[i] = 0;
            i = i + 1;
        }
        if (prereq_count >= MAX_PREREQS) return fail(2, "make: prerequisite table full");
        if (copy_str(prereq_names + prereq_count * NAME_CAP, p, NAME_CAP) < 0) return fail(2, "make: prereq name too long");
        prereq_count = prereq_count + 1;
        rule_prereq_count[idx] = rule_prereq_count[idx] + 1;
        if (j == 0) break;
    }
    return 0;
}

int add_rule(char *line) {
    char *target;
    int i;
    int j;
    int idx;
    int start;
    int rc;
    i = 0;
    while (line[i] != 0) {
        if (line[i] == '%') return fail(1, "make: patterns unsupported");
        if (line[i] == ':') break;
        i = i + 1;
    }
    if (line[i] != ':') return fail(1, "make: syntax error");
    start = i;
    line[i] = 0;
    j = i;
    while (j > 0 && (line[j - 1] == ' ' || line[j - 1] == 9)) j = j - 1;
    line[j] = 0;
    target = line;
    while (*target == ' ' || *target == 9) target = target + 1;
    if (*target == 0 || *target == '.') return fail(1, "make: syntax error");
    i = 0;
    while (target[i] != 0) {
        if (target[i] == ' ' || target[i] == 9) return fail(1, "make: syntax error");
        i = i + 1;
    }
    if (find_rule(target) >= 0) return fail(1, "make: duplicate target");
    if (rule_count >= MAX_RULES) return fail(2, "make: rule capacity exceeded");
    idx = rule_count;
    if (copy_str(rule_names + idx * NAME_CAP, target, NAME_CAP) < 0) return fail(2, "make: target name too long");
    rule_prereq_count[idx] = 0;
    rule_recipe_count[idx] = 0;
    rule_state[idx] = 0;
    rc = add_prereqs(idx, line, start + 1);
    if (rc != 0) return rc;
    rule_count = rule_count + 1;
    current_rule = idx;
    return 0;
}

int add_recipe(char *line) {
    if (current_rule < 0) return fail(1, "make: recipe without a target");
    if (recipe_count >= MAX_RECIPES) return fail(2, "make: recipe capacity exceeded");
    if (copy_str(recipe_text + recipe_count * RECIPE_CAP, line, RECIPE_CAP) < 0) return fail(2, "make: recipe capacity exceeded");
    recipe_count = recipe_count + 1;
    rule_recipe_count[current_rule] = rule_recipe_count[current_rule] + 1;
    return 0;
}

int parse_line() {
    char *p;
    int i;
    int rc;
    p = linebuf;
    while (*p == ' ' || *p == 9) p = p + 1;
    if (*p == 0) return 0;
    if (linebuf[0] != 9 && *p == '#') return 0;
    if (linebuf[0] == 9) {
        rc = expand_line(linebuf + 1, parsebuf, LINE_CAP);
        if (rc == -2) return fail(2, "make: expanded line too long");
        if (rc < 0) return fail(1, "make: variable syntax error");
        if (rc == 0) return fail(1, "make: empty recipe");
        if (rc > SHELL_LINE_CAP) return fail(2, "make: shell recipe too long");
        return add_recipe(parsebuf);
    }
    i = 0;
    while (p[i] != 0 && p[i] != '=' && p[i] != ':') i = i + 1;
    if (p[i] == '=') {
        current_rule = -1;
        return add_variable(p, i);
    }
    if (p[i] != ':') return fail(1, "make: syntax error");
    rc = expand_line(p, parsebuf, LINE_CAP);
    if (rc == -2) return fail(2, "make: expanded line too long");
    if (rc < 0) return fail(1, "make: variable syntax error");
    return add_rule(parsebuf);
}

int parse_makefile(char *path) {
    int fd;
    int r;
    int rc;
    fd = _sopenf(path, O_READ);
    if (fd < 0) return fail(3, "make: makefile open I/O error");
    while (1) {
        r = read_line(fd);
        if (r == -1) break;
        if (r == -2) {
            _sclose(fd);
            return fail(3, "make: makefile read I/O error");
        }
        if (r == -3) {
            _sclose(fd);
            return fail(2, "make: line capacity exceeded");
        }
        rc = parse_line();
        if (rc != 0) {
            _sclose(fd);
            return rc;
        }
    }
    if (_sclose(fd) < 0) return fail(3, "make: makefile close I/O error");
    return 0;
}

int run_rules(int idx, char *target) {
    char *p;
    int i;
    int j;
    int rc;
    int start;
    start = 0;
    j = 0;
    while (j < idx) {
        start = start + rule_recipe_count[j];
        j = j + 1;
    }
    i = 0;
    while (i < rule_recipe_count[idx]) {
        p = recipe_text + (start + i) * RECIPE_CAP;
        rc = run_recipe(p, target);
        if (rc != 0) return rc;
        i = i + 1;
    }
    return 0;
}

int stat_rule(int idx) {
    int rc;
    rc = get_mtime(rule_names + idx * NAME_CAP);
    if (rc == 0) {
        rule_stamp_lo[idx] = mtime[0];
        rule_stamp_hi[idx] = mtime[1];
    }
    if (rc == -1) {
        rule_stamp_lo[idx] = 65535;
        rule_stamp_hi[idx] = 65535;
    }
    return rc;
}

int stamp_newer(int idx) {
    if (rule_stamp_lo[idx] == 65535 && rule_stamp_hi[idx] == 65535) return 0;
    if (mtime[1] != rule_stamp_hi[idx]) return mtime[1] > rule_stamp_hi[idx];
    return mtime[0] > rule_stamp_lo[idx];
}

int check_prereq(char *name, int idx, int built) {
    int rc;
    rc = get_mtime(name);
    if (rc == -1 && !built) {
        fail(1, "make: missing prerequisite");
        return -1;
    }
    if (rc < 0) {
        fail(3, "make: prereq stat I/O error");
        return -3;
    }
    if (stamp_newer(idx)) return 1;
    return 0;
}

int finish_walk() {
    int idx;
    int rc;
    int stale;
    idx = walk_rule[walk_top];
    stale = walk_stale[walk_top];
    if (stale) {
        rc = run_rules(idx, rule_names + idx * NAME_CAP);
        if (rc != 0) return rc;
    }
    rule_state[idx] = 2;
    if (dry_run && stale) {
        rule_state[idx] = 3;
        walk_top = walk_top - 1;
        if (walk_top < 0) return 0;
        walk_stale[walk_top] = 1;
        return -1;
    }
    rc = stat_rule(idx);
    if (rc == -2) return fail(3, "make: target stat I/O error");
    walk_top = walk_top - 1;
    if (walk_top < 0) return 0;
    idx = walk_rule[walk_top];
    if (rc == -1) walk_stale[walk_top] = 1;
    if (rc == 0 && stamp_newer(idx)) walk_stale[walk_top] = 1;
    return -1;
}

int visit_prereq() {
    char *p;
    int idx;
    int rc;
    int child;
    idx = walk_rule[walk_top];
    p = prereq_names;
    child = 0;
    while (child < idx) {
        p = p + rule_prereq_count[child] * NAME_CAP;
        child = child + 1;
    }
    p = p + walk_prereq[walk_top] * NAME_CAP;
    walk_prereq[walk_top] = walk_prereq[walk_top] + 1;
    child = find_rule(p);
    if (child < 0) {
        rc = check_prereq(p, idx, 0);
        if (rc < 0) return 0 - rc;
        if (rc > 0) walk_stale[walk_top] = 1;
        return -1;
    }
    if (rule_state[child] == 1) return fail(1, "make: dependency cycle");
    if (rule_state[child] >= 2) {
        if (rule_state[child] == 3) {
            walk_stale[walk_top] = 1;
            return -1;
        }
        rc = check_prereq(p, idx, 1);
        if (rc < 0) return 0 - rc;
        if (rc > 0) walk_stale[walk_top] = 1;
        return -1;
    }
    if (walk_top >= MAX_DEPTH - 1) return fail(2, "make: dependency too deep");
    walk_top = walk_top + 1;
    walk_rule[walk_top] = child;
    walk_prereq[walk_top] = 0;
    rule_state[child] = 1;
    rc = stat_rule(child);
    if (rc == -2) return fail(3, "make: target stat I/O error");
    walk_stale[walk_top] = rc == -1;
    return -1;
}

int build_name(char *name) {
    int idx;
    int rc;
    idx = find_rule(name);
    if (idx < 0) {
        rc = get_mtime(name);
        if (rc == -1) return fail(1, "make: missing prerequisite");
        if (rc < 0) return fail(3, "make: prereq stat I/O error");
        return 0;
    }
    if (rule_state[idx] >= 2) return 0;
    if (rule_state[idx] == 1) return fail(1, "make: dependency cycle");
    walk_top = 0;
    walk_rule[0] = idx;
    walk_prereq[0] = 0;
    rule_state[idx] = 1;
    rc = stat_rule(idx);
    if (rc == -2) return fail(3, "make: target stat I/O error");
    walk_stale[0] = rc == -1;
    while (walk_top >= 0) {
        idx = walk_rule[walk_top];
        if (walk_prereq[walk_top] >= rule_prereq_count[idx]) {
            rc = finish_walk();
        } else {
            rc = visit_prereq();
        }
        if (rc >= 0) return rc;
    }
    return 0;
}

int main(int ac, char **av) {
    char *mkfile;
    char *arg;
    int i;
    int rc;
    mkfile = "MAKEFILE";
    dry_run = 0;
    i = 1;
    while (i < ac) {
        arg = av[i];
        if (str_eq(arg, "-n")) {
            dry_run = 1;
            i = i + 1;
        } else if (str_eq(arg, "-f")) {
            if (i + 1 >= ac) return fail(1, "usage: make [-n] [-f file]");
            mkfile = av[i + 1];
            i = i + 2;
        } else if (arg[0] == '-') {
            return fail(1, "usage: make [-n] [-f file]");
        } else {
            break;
        }
    }
    rc = parse_makefile(mkfile);
    if (rc != 0) return rc;
    if (rule_count == 0) return fail(1, "make: no targets");
    if (i >= ac) return build_name(rule_names);
    while (i < ac) {
        rc = build_name(av[i]);
        if (rc != 0) return rc;
        i = i + 1;
    }
    return 0;
}
