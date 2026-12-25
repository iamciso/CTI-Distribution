-- Título y etiqueta TLP/PAP en la cabecera de todas las páginas del PDF, también la primera.
-- (Las variables de defaults.yaml no se interpolan entre sí, así que tiene que ponerlo un filtro.)
function Pandoc(doc)
  if not FORMAT:match('latex') then return nil end
  local function tex(value)
    if not value then return '' end
    local text = pandoc.utils.stringify(value)
    return (pandoc.write(pandoc.Pandoc({ pandoc.Plain({ pandoc.Str(text) }) }), 'latex'):gsub('%s+$', ''))
  end
  local marks = {}
  for _, key in ipairs({ 'tlp', 'pap' }) do
    if doc.meta[key] then marks[#marks + 1] = tex(doc.meta[key]) end
  end
  local header = table.concat({
    '\\usepackage{fancyhdr}',
    '\\setlength{\\headheight}{15pt}',
    '\\fancypagestyle{plain}{}',
    '\\pagestyle{fancy}',
    '\\fancyhf{}',
    '\\fancyhead[L]{\\small ' .. tex(doc.meta.title) .. '}',
    '\\fancyhead[R]{\\small\\textbf{' .. table.concat(marks, ' · ') .. '}}',
    '\\fancyfoot[C]{\\small Página \\thepage}',
  }, '\n')
  local includes = doc.meta['header-includes']
  local list = pandoc.List()
  if includes then
    if pandoc.utils.type(includes) == 'List' then list:extend(includes) else list:insert(includes) end
  end
  list:insert(pandoc.MetaBlocks({ pandoc.RawBlock('latex', header) }))
  doc.meta['header-includes'] = list
  return doc
end
