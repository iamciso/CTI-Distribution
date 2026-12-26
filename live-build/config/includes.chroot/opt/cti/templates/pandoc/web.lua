-- Documentación local: los enlaces entre documentos apuntan a su versión HTML.
function Link(link)
  if not link.target:match('^%a+:') then link.target = link.target:gsub('%.md', '.html') end
  return link
end
