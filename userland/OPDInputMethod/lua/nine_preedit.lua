-- The text field shows the pinyin of the candidate instead of the digits. rime-ice's t9_preedit, which would show 〔半角〕 for the symbols of the key 1.
return function(input)
    for cand in input:iter() do
        cand:get_genuine().preedit = cand.comment:find("^%a") and cand.comment or cand.text
        yield(cand)
    end
end
