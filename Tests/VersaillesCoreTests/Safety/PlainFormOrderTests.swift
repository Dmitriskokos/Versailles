import Testing
@testable import VersaillesCore

@Suite("The words that send a plain form")
struct PlainFormOrderTests {
    @Test("an order, and not one word more", arguments: [
        "envia o formulário", "Versailles, envia o formulário, por favor.", "pode enviar o formulário", "manda esse formulário agora", "envia o formulário de contato", "faz a inscrição",
        "faz o meu cadastro", "submit the form", "please send the form", "send the contact form", "sign me up", "não envia o formulário\nenvia o formulário",
    ])
    func form(_ said: String) { #expect(PlainForm.asked(in: said) == .form) }

    @Test(arguments: ["se inscreve na newsletter", "me inscreve na newsletter", "assina a newsletter", "subscribe to the newsletter", "sign me up for the newsletter"])
    func newsletter(_ said: String) { #expect(PlainForm.asked(in: said) == .newsletter) }

    @Test("a question, a doubt, another time, a second thing or somebody else's words are no order", arguments: [
        "can I send the form?", "could I submit the form?", "can I send the form", "posso enviar o formulário?", "envia o formulário?", "será que envio o formulário?", "eu já enviei o formulário",
        "já mandei o formulário", "I already sent the form", "eu envio o formulário", "you send the form", "envia o formulário, ou melhor, cancela", "envia o formulário, esquece",
        "envia o formulário, deixa pra lá", "submit the form, cancel that", "envia o formulário, para", "submit the form, stop", "envia o formulário, espera", "submit the form, wait",
        "escreve envia o formulário", "type submit the form", "o site diz envia o formulário", "o site diz: envia o formulário", "“envia o formulário”", "resume a página e envia o formulário",
        "envia o formulário só se estiver certo", "envia o formulário amanhã", "envia o formulário às 18h", "envia o formulário segunda", "talvez envia o formulário", "send the form to Bob",
        "envia o formulário e depois avisa a Ana", "não, envia o formulário", "não envia o formulário", "envia o formulário\nnão envia", "envia o formulário\nresume a página",
        "clica em cadastrar", "compartilha esse arquivo com a Ana", "anexa essa foto", "limpa o histórico", "manda oi pra Ana", "", "envia", "send it",
    ])
    func none(_ said: String) { #expect(PlainForm.asked(in: said) == nil) }
}
