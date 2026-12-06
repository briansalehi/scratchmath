" Syntax for the scratchmath input pane: everything is math mode, so ^ _ & are never errors.
if exists('b:current_syntax') | finish | endif

syntax match smNumber  /\<\d\+\%(\.\d\+\)\?\>/
syntax match smOp      /[=+\-*\/<>|!']/
syntax match smScript  /[_^]/
syntax match smAlign   /&/
syntax match smDelim   /[(){}\[\]]/
syntax match smCommand /\\[a-zA-Z@]\+\*\?/
syntax match smSymbol  /\\[^a-zA-Z@]/
syntax match smRowSep  /\\\\/
syntax match smEnv     /\\\%(begin\|end\)\s*{[^}]*}/ contains=smDelim
syntax match smComment /%.*$/

highlight default link smNumber  Number
highlight default link smOp      Operator
highlight default link smScript  Special
highlight default link smAlign   Special
highlight default link smDelim   Delimiter
highlight default link smCommand Function
highlight default link smSymbol  Special
highlight default link smRowSep  Special
highlight default link smEnv     Keyword
highlight default link smComment Comment

let b:current_syntax = 'scratchmath'
