" Syntax for the scratchmath input pane with Typst input: everything is math mode.
if exists('b:current_syntax') | finish | endif

syntax match smNumber  /\<\d\+\%(\.\d\+\)\?\>/
syntax match smOp      /[=+\-*\/<>|!':~]/
syntax match smScript  /[_^]/
syntax match smAlign   /&/
syntax match smDelim   /[(){}\[\],;]/
" a name of two or more letters is a symbol or function; single letters are variables
syntax match smCommand /\<\a\a\+\%(\.\a\+\)*\>/
syntax match smEnv     /#\a[a-zA-Z0-9_-]*\%(\.\a[a-zA-Z0-9_-]*\)*/
syntax match smSymbol  /\\\S/
syntax match smRowSep  /\\\ze\%(\s\|$\)/
syntax region smString start=/"/ skip=/\\./ end=/"/
syntax match smComment /\/\/.*$/
syntax region smComment start=/\/\*/ end=/\*\//

highlight default link smNumber  Number
highlight default link smOp      Operator
highlight default link smScript  Special
highlight default link smAlign   Special
highlight default link smDelim   Delimiter
highlight default link smCommand Function
highlight default link smSymbol  Special
highlight default link smRowSep  Special
highlight default link smEnv     Keyword
highlight default link smString  String
highlight default link smComment Comment

let b:current_syntax = 'scratchmath_typst'
