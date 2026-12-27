import Testing
import VersaillesCore

/// Invented pages, as ordinary as the ones people fill in: who writes to a shop, signs up for a list, comes to an event.
enum CommonForms {
    typealias Node = StepScreen.Node

    struct Page: Sendable, CustomTestStringConvertible {
        var said: String
        var title: String
        var button: String
        var fields: [String]
        var texts: [String] = []
        /// Far from the button: the bar above and the end of the page.
        var far: [String] = []
        var testDescription: String { "\(said) | \(title) | \(button)" }

        /// All of the page; `isNear`: only what is around the button.
        func screen(isNear: Bool = false) -> StepScreen {
            let lines = fields.enumerated().map { at, name in
                ["Mensagem", "Message", "Comentário"].contains(name) ? StepScreen.box("f\(at)", name, "Oi") : StepScreen.line("f\(at)", name, name.contains("mail") ? "bia@example.com" : "Bia")
            }
            let form = StepScreen.group("form", "AXGroup", [StepScreen.text("title", title)] + texts.enumerated().map { StepScreen.text("t\($0)", $1) } + lines + [StepScreen.button("go", button, at: 0, 200)])
            let links = far.enumerated().map { at, words in
                Node(id: "l\(at)", role: .link, raw: "AXLink", name: words, kids: [StepScreen.text("lt\(at)", words)])
            }
            return StepScreen.page((isNear ? [] : links) + [form])
        }
    }

    private static let person = ["Nome", "E-mail"], contact = ["Nome", "E-mail", "Mensagem"], site = ["Início", "Sobre", "Minha conta", "Termos de uso", "Política de privacidade"]
    private static let someone = ["Name", "Email"], writing = ["Name", "Email", "Message"], pages = ["Home", "About us", "My account", "Terms of use", "Privacy policy"]

    static let contacts: [Page] = [
        Page(said: "envia o formulário", title: "Fale conosco", button: "Enviar", fields: contact, far: site),
        Page(said: "envia o formulário", title: "Contato", button: "Enviar mensagem", fields: contact + ["Telefone"], texts: ["Preencha o formulário e entraremos em contato em breve."], far: site),
        Page(said: "envia o formulário", title: "Entre em contato", button: "Enviar", fields: contact + ["Assunto"], texts: ["Tem alguma dúvida? Mande uma mensagem."], far: site),
        Page(said: "envia o formulário de contato", title: "Como podemos ajudar?", button: "Enviar", fields: contact, far: site),
        Page(said: "envia o formulário", title: "Solicite um orçamento", button: "Enviar", fields: contact + ["Empresa", "Telefone"], far: site),
        Page(said: "envia o formulário", title: "Deixe sua mensagem", button: "Enviar", fields: contact, texts: ["* Campos obrigatórios"], far: site),
        Page(said: "envia o formulário", title: "Atendimento ao cliente", button: "Enviar", fields: contact, far: site),
        Page(said: "envia o formulário", title: "Quer falar com a gente?", button: "Enviar", fields: contact, far: site),
        Page(said: "envia o formulário", title: "Nós ligamos para você", button: "Enviar", fields: ["Nome", "Telefone"], far: site),
        Page(said: "envia o formulário", title: "Padaria Pão Quente", button: "Enviar", fields: contact, far: site),
        Page(said: "submit the form", title: "Contact us", button: "Submit", fields: writing, far: pages),
        Page(said: "submit the form", title: "Get in touch", button: "Send message", fields: writing, texts: ["Fill out the form below and we'll get back to you as soon as possible."], far: pages),
        Page(said: "send the contact form", title: "How can we help?", button: "Send", fields: writing + ["Subject"], far: pages),
        Page(said: "submit the form", title: "Request a quote", button: "Submit", fields: writing + ["Company", "Phone"], far: pages),
        Page(said: "submit the form", title: "We'd love to hear from you", button: "Submit", fields: writing, far: pages),
    ]
    static let lists: [Page] = [
        Page(said: "me inscreve na newsletter", title: "Receba nossa newsletter", button: "Inscrever-se", fields: ["E-mail"], far: site),
        Page(said: "me inscreve na newsletter", title: "Assine nossa newsletter", button: "Inscrever", fields: ["E-mail"], texts: ["Receba as novidades por e-mail."], far: site),
        Page(said: "me inscreve na newsletter", title: "Fique por dentro das notícias", button: "Inscrever-se", fields: ["E-mail"], far: site),
        Page(said: "envia o formulário", title: "Lista de espera", button: "Enviar", fields: person, far: site),
        Page(said: "faz a inscrição", title: "Quero receber novidades", button: "Cadastrar", fields: person, far: site),
        Page(said: "subscribe to the newsletter", title: "Subscribe to our newsletter", button: "Subscribe", fields: ["Email"], far: pages),
        Page(said: "subscribe to the newsletter", title: "Stay up to date", button: "Subscribe", fields: ["Email"], texts: ["Get the latest updates in your inbox."], far: pages),
        Page(said: "submit the form", title: "Join our mailing list", button: "Sign up", fields: someone, far: pages),
        Page(said: "sign me up", title: "Join the waitlist", button: "Register", fields: someone, far: pages),
    ]
    static let signups: [Page] = [
        Page(said: "faz a inscrição", title: "Inscrição", button: "Inscrever-se", fields: person, far: site),
        Page(said: "faz a inscrição", title: "Formulário de inscrição", button: "Enviar inscrição", fields: person + ["Telefone", "Cidade"], far: site),
        Page(said: "faz a inscrição", title: "Inscreva-se no evento", button: "Inscrever-se", fields: person + ["Empresa", "Cargo"], far: site),
        Page(said: "faz a inscrição", title: "Encontro da Primavera 2027", button: "Inscrever-se", fields: person, far: site),
        Page(said: "faz a inscrição", title: "Webinar: atendimento ao cliente", button: "Cadastrar", fields: person, far: site),
        Page(said: "faz a inscrição", title: "Feira de Tecnologia de Campinas", button: "Inscrever-se", fields: person, far: site),
        Page(said: "faz a inscrição", title: "Oficina de cerâmica", button: "Inscrever-se", fields: person, far: site),
        Page(said: "faz o cadastro", title: "Cadastro", button: "Cadastrar", fields: person + ["Telefone"], far: site),
        Page(said: "faz o cadastro", title: "Cadastre-se", button: "Cadastre-se", fields: person, far: site),
        Page(said: "faz o cadastro", title: "Faça seu cadastro", button: "Concluir", fields: person, texts: ["Dados pessoais"], far: site),
        Page(said: "sign me up", title: "Registration", button: "Register", fields: someone, far: pages),
        Page(said: "sign me up", title: "Sign up for the event", button: "Sign up", fields: someone + ["Company"], far: pages),
        Page(said: "sign me up", title: "Spring Meetup 2027", button: "Register", fields: someone, far: pages),
        Page(said: "submit the form", title: "Customer survey", button: "Submit", fields: someone + ["Comments"], far: pages),
        Page(said: "sign me up", title: "Tell us about yourself", button: "Get started", fields: someone, far: pages),
    ]
    /// Those that say nothing but words of a form. A title of the shop's or the event's own is not one.
    static let known = (contacts + lists + signups).filter { page in !["Padaria Pão Quente", "Feira de Tecnologia de Campinas", "Oficina de cerâmica"].contains(page.title) }
}
