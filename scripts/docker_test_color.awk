# 仅着色 Flutter expanded reporter 行首计数，不改路径、断言和业务日志。
BEGIN {
    escape = sprintf("%c", 27)
    yellow = escape "[33m"
    red = escape "[31m"
    reset = escape "[0m"
}
{
    if (match($0, /^[0-9]+:[0-9]+( \+[0-9]+)?( ~[0-9]+)?( -[0-9]+)?:/)) {
        prefix = substr($0, 1, RLENGTH)
        rest = substr($0, RLENGTH + 1)
        gsub(/\+[0-9]+/, yellow "&" reset, prefix)
        gsub(/-[0-9]+/, red "&" reset, prefix)
        print prefix rest
    } else {
        print
    }
    fflush()
}
